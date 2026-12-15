const std = @import("std");
const rl = @import("raylib");
const res = @import("root").app_types;
const asset = @import("root").asset;
const helper = @import("root").helper;

pub const ImageRenderer = struct {
    const Self = @This();
    texture_id: res.TextureId,
    spritesheet_config: ?asset.SpritesheetConfig,
    flip_h: bool,
    tint: rl.Color,

    pub fn init(
        texture_id: res.TextureId,
        flip_h: bool,
        tint: rl.Color,
        spritesheet_config: ?asset.SpritesheetConfig,
    ) Self {
        return .{
            .texture_id = texture_id,
            .flip_h = flip_h,
            .spritesheet_config = spritesheet_config,
            .tint = tint,
        };
    }

    pub fn drawJob(
        self: *const Self,
        texture_db: *const asset.TextureDatabase,
        position: rl.Vector2,
        z_order: isize,
    ) !DrawJob {
        const texture_res: *asset.TextureResource = try texture_db.getTextureById(self.texture_id);
        return .{
            .texture_id = self.texture_id,
            .texture_res = texture_res,
            .draw_position = position,
            .flip_h = self.flip_h,
            .z_order = z_order,
            .tint = self.tint,
            .rect = null,
        };
    }

    pub fn frameDrawJob(
        self: *const Self,
        texture_db: *const asset.TextureDatabase,
        position: rl.Vector2,
        z_order: isize,
        rect: rl.Rectangle,
    ) !DrawJob {
        var draw_job: DrawJob = try self.drawJob(texture_db, position, z_order);
        draw_job.rect = rect;
        return draw_job;
    }
};

pub fn draw(draw_job: *const DrawJob) void {
    const texture_res = draw_job.texture_res;
    const w_f: f32 = @floatFromInt(texture_res.texture.width);
    const h_f: f32 = @floatFromInt(texture_res.texture.height);
    var draw_src: rl.Rectangle = .init(0, 0, w_f, h_f);
    var draw_dest: rl.Rectangle =
        .{
            .x = draw_job.draw_position.x,
            .y = draw_job.draw_position.y,
            .width = w_f,
            .height = h_f,
        };

    var origin: rl.Vector2 = .zero();

    if (draw_job.rect != null) {
        draw_src = draw_job.rect.?;
        draw_dest.width = draw_job.rect.?.width;
        draw_dest.height = draw_job.rect.?.height;
    }

    switch (texture_res.pivot) {
        asset.Pivot.top_left => {},
        asset.Pivot.bottom_center => {
            origin.x = draw_src.width / 2;
            origin.y = draw_src.height;
        },
    }

    if (draw_job.flip_h) {
        draw_src = helper.computeMirroredRectH(draw_src);
        origin.x = draw_dest.width - origin.x;
    }

    rl.drawTexturePro(
        texture_res.texture,
        draw_src,
        draw_dest,
        origin,
        0,
        draw_job.tint,
    );
}

fn drawJobComparator(_: void, x: DrawJob, y: DrawJob) bool {
    // sort by z first
    if (x.z_order != y.z_order) {
        return x.z_order < y.z_order;
    }

    // for same z, use y sorting
    return x.draw_position.y < y.draw_position.y;
}

pub fn sortDrawJobs(draw_jobs: *std.ArrayList(DrawJob)) void {
    std.mem.sort(DrawJob, draw_jobs.items, {}, drawJobComparator);
}

pub const DrawJob = struct {
    const Self = @This();
    texture_id: res.TextureId,
    texture_res: *const asset.TextureResource,
    draw_position: rl.Vector2,
    flip_h: bool,
    z_order: isize,
    tint: rl.Color,
    rect: ?rl.Rectangle,

    pub fn init(
        texture_id: res.TextureId,
        texture_res: *const asset.TextureResource,
        draw_position: rl.Vector2,
        flip_h: bool,
        z_order: isize,
        tint: rl.Color,
        rect: ?rl.Rectangle,
    ) Self {
        return .{
            .texture_id = texture_id,
            .texture_res = texture_res,
            .draw_position = draw_position,
            .flip_h = flip_h,
            .z_order = z_order,
            .tint = tint,
            .rect = rect,
        };
    }
};
