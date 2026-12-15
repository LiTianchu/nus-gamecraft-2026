const std = @import("std");
const render = @import("root").renderer;
const asset = @import("root").asset;
const rl = @import("raylib");
const helper = @import("root").helper;

pub const SpriteFrameCoord = struct {
    x: usize,
    y: usize,
};

pub const AnimationError = error{
    ClipTagNotFound,
    InvalidAnimationClip,
    InvalidAnimationProgress,
};

pub const AnimatedImage = struct {
    const Self = @This();
    renderer: render.ImageRenderer,
    clips: std.StringHashMap(AnimationClipConfig),
    curr_clip: [:0]const u8,
    curr_clip_progress_sec: f32,
    curr_fr_cell_x: usize,
    curr_fr_cell_y: usize,
    is_playing_animation: bool,

    pub fn init(gpa: std.mem.Allocator, renderer: render.ImageRenderer) Self {
        if (renderer.spritesheet_config == null) {
            @panic("ImageRenderer used by AnimatedImage must have a SpritesheetConfig!");
        }

        return .{
            .clips = .init(gpa),
            .renderer = renderer,
            .curr_clip = "",
            .curr_fr_cell_x = 0,
            .curr_fr_cell_y = 0,
            .curr_clip_progress_sec = 0,
            .is_playing_animation = false,
        };
    }

    pub fn deinit(self: *Self) void {
        self.clips.deinit();
    }

    pub fn startNewAnimation(self: *Self, tag: [:0]const u8) AnimationError!void {
        const clip_ptr = self.clips.getPtr(tag) orelse return AnimationError.ClipTagNotFound;
        self.is_playing_animation = true;
        self.curr_clip = tag;
        self.curr_fr_cell_x = clip_ptr.start_cell_x;
        self.curr_fr_cell_y = clip_ptr.start_cell_y;
        self.curr_clip_progress_sec = 0.0;
    }

    pub fn addClip(self: *Self, tag: [:0]const u8, clip: AnimationClipConfig) !void {
        std.debug.assert(self.renderer.spritesheet_config != null);
        if (clip.start_cell_x < 0 or
            clip.start_cell_y < 0 or
            clip.end_cell_x > self.renderer.spritesheet_config.?.cols or
            clip.end_cell_y > self.renderer.spritesheet_config.?.rows)
        {
            @panic("AnimationClipConfig cell coordinate must be within the spritesheet cell count dimensions!");
        }

        try self.clips.put(tag, clip);
    }

    pub fn getCurrFrameDrawRect(self: *const Self, texture_db: *const asset.TextureDatabase) !rl.Rectangle {
        std.debug.assert(self.renderer.spritesheet_config != null);
        const texture_res: *asset.TextureResource = try texture_db.getTextureById(self.renderer.texture_id);
        const size_x: f32 = @floatFromInt(texture_res.texture.width);
        const size_y: f32 = @floatFromInt(texture_res.texture.height);

        const cell_size = helper.computeCellSize(
            .init(size_x, size_y),
            self.renderer.spritesheet_config.?.cols,
            self.renderer.spritesheet_config.?.rows,
        );

        return .{
            .x = @as(f32, @floatFromInt(self.curr_fr_cell_x)) * cell_size.x,
            .y = @as(f32, @floatFromInt(self.curr_fr_cell_y)) * cell_size.y,
            .width = cell_size.x,
            .height = cell_size.y,
        };
    }

    pub fn frameDrawJob(
        self: *const Self,
        texture_db: *const asset.TextureDatabase,
        position: rl.Vector2,
        z_order: isize,
    ) !render.DrawJob {
        return try self.renderer.frameDrawJob(
            texture_db,
            position,
            z_order,
            try self.getCurrFrameDrawRect(texture_db),
        );
    }

    pub fn update(self: *Self, delta_time: f32) !void {
        if (!self.is_playing_animation) {
            return;
        }
        self.curr_clip_progress_sec += delta_time;
        const total_sec = try self.getClipTotalSec(self.curr_clip);
        const clip_ptr = self.clips.getPtr(self.curr_clip) orelse return AnimationError.ClipTagNotFound;
        std.debug.assert(self.renderer.spritesheet_config != null);

        const fr_coord: SpriteFrameCoord = try clip_ptr.getFrame(
            self.renderer.spritesheet_config.?.cols,
            self.curr_clip_progress_sec,
        );

        if (fr_coord.x != self.curr_fr_cell_x or fr_coord.y != self.curr_fr_cell_y) {
            self.curr_fr_cell_x = fr_coord.x;
            self.curr_fr_cell_y = fr_coord.y;
            // std.debug.print("Frame cell advanced at {}, new cell: ({},{})\n", .{ self.curr_clip_progress_sec, fr_coord.x, fr_coord.y });
        }

        // stop animation if not looping and total sec reached
        if (!clip_ptr.loop and self.curr_clip_progress_sec >= total_sec) {
            self.is_playing_animation = false;
            std.debug.print("Animation finished, total sec: {}!\n", .{self.curr_clip_progress_sec});
        } else if (self.curr_clip_progress_sec >= total_sec) {
            // wrap around the animation
            self.curr_clip_progress_sec = 0.0;
        }
    }

    pub fn getClipTotalSec(self: *const Self, tag: [:0]const u8) AnimationError!f32 {
        const clip_ptr = self.clips.getPtr(tag) orelse return AnimationError.ClipTagNotFound;
        std.debug.assert(self.renderer.spritesheet_config != null);
        return try clip_ptr.totalSec(self.renderer.spritesheet_config.?.cols);
    }
};

pub const AnimationClipConfig = struct {
    const Self = @This();
    start_cell_x: usize,
    start_cell_y: usize,
    end_cell_x: usize,
    end_cell_y: usize,
    frame_per_sec: f32,
    loop: bool,

    pub fn init(
        start_cell_x: usize,
        start_cell_y: usize,
        end_cell_x: usize,
        end_cell_y: usize,
        frame_per_sec: f32,
        loop: bool,
    ) Self {
        if (end_cell_x < start_cell_x or end_cell_y < start_cell_y) {
            @panic("AnimationClipConfig end_cell must be larger than start_cell!");
        }
        return .{
            .start_cell_x = start_cell_x,
            .start_cell_y = start_cell_y,
            .end_cell_x = end_cell_x,
            .end_cell_y = end_cell_y,
            .frame_per_sec = frame_per_sec,
            .loop = loop,
        };
    }

    /// Frame number is 0 indexed
    pub fn getFrameIndex(self: *const Self, cells_per_row: usize, clip_progress_sec: f32) AnimationError!usize {
        const total_time: f32 = try self.totalSec(cells_per_row);
        if (clip_progress_sec < 0.0) {
            return AnimationError.InvalidAnimationProgress;
        }

        const total_frames: usize = try self.totalFrames(cells_per_row);

        if (total_frames == 0) {
            return 0;
        }

        if (clip_progress_sec >= total_time) {
            return total_frames - 1; // return the last frame
        }

        const ratio = clip_progress_sec / total_time;
        const total_frame_f: f32 = @floatFromInt(total_frames);

        return @intFromFloat(@floor(ratio * total_frame_f));
    }

    pub fn getFrame(self: *const Self, cells_per_row: usize, clip_progress_sec: f32) AnimationError!SpriteFrameCoord {
        const fr_index: usize = std.math.clamp(
            try self.getFrameIndex(cells_per_row, clip_progress_sec),
            0,
            (try self.totalFrames(cells_per_row)) - 1,
        );

        const x: usize = fr_index % cells_per_row;
        const y: usize = @divTrunc(fr_index, cells_per_row) + self.start_cell_y;
        return .{ .x = x, .y = y };
    }

    pub fn totalFrames(self: *const Self, cells_per_row: usize) AnimationError!usize {
        if (self.end_cell_x < self.start_cell_x or self.end_cell_y < self.start_cell_y) {
            return AnimationError.InvalidAnimationClip;
        }
        const x = self.end_cell_x - self.start_cell_x + 1;
        const y = self.end_cell_y - self.start_cell_y + 1;

        if ((self.end_cell_x + 1) == cells_per_row) {
            if (x * y == 0) {
                return 0;
            }

            return x * y;
        } else {
            if (cells_per_row * y - (cells_per_row - (self.end_cell_x + 1)) == 0) {
                return 0;
            }
            return cells_per_row * y - (cells_per_row - (self.end_cell_x + 1));
        }
    }

    pub fn totalSec(self: *const Self, cells_per_row: usize) !f32 {
        const total_frames: f32 = @floatFromInt(try self.totalFrames(cells_per_row));
        return total_frames / self.frame_per_sec;
    }
};
