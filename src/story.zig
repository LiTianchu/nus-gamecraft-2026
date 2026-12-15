const std = @import("std");
const asset = @import("root").asset;
const rl = @import("raylib");
const player = @import("root").player;
const res = @import("root").app_types;

pub const StoryEvent = struct {
    const Self = @This();
    gpa: std.mem.Allocator,
    story_event_id: usize,
    name: [:0]const u8,
    paragraphs: std.ArrayList([:0]const u8),
    progress_required: f32,
    texture_id: res.TextureId,

    pub fn init(gpa: std.mem.Allocator, story_event_id: usize, name: [:0]const u8, progress_required: f32, texture_id: usize) Self {
        return .{
            .gpa = gpa,
            .story_event_id = story_event_id,
            .name = name,
            .paragraphs = .empty,
            .progress_required = progress_required,
            .texture_id = texture_id,
        };
    }

    pub fn deinit(self: *Self) void {
        self.gpa.free(self.name);
        for (self.paragraphs.items) |p| {
            self.gpa.free(p);
        }
        self.paragraphs.deinit(self.gpa);
    }

    pub fn addParagraph(self: *Self, text: [:0]const u8) !void {
        try self.paragraphs.append(self.gpa, text);
    }

    pub fn fromJson(
        gpa: std.mem.Allocator,
        source: []const u8,
        texture_db: *const asset.TextureDatabase,
    ) !Self {
        const Definition = struct {
            story_event_id: usize,
            name: [:0]const u8,
            paragraphs: [][:0]const u8,
            progress_required: f32,
            texture_path: [:0]const u8,
        };

        const parsed = try std.json.parseFromSlice(Definition, gpa, source, .{});
        defer parsed.deinit();
        const definition = parsed.value;

        if (!std.math.isFinite(definition.progress_required) or definition.progress_required < 0) {
            return error.InvalidStoryEventProgressRequired;
        }

        var event: StoryEvent = .init(
            gpa,
            definition.story_event_id,
            try gpa.dupeSentinel(u8, definition.name, 0),
            definition.progress_required,
            texture_db.already_loaded.get(definition.texture_path) orelse return error.StoryEventIllustrationNotLoaded,
        );
        errdefer event.deinit();

        for (definition.paragraphs) |para| {
            const text = try gpa.dupeSentinel(u8, para, 0);
            errdefer gpa.free(text);
            try event.addParagraph(text);
        }

        return event;
    }
};

pub fn loadStoryEventsFromFolder(
    gpa: std.mem.Allocator,
    result: *std.ArrayList(StoryEvent),
    folder_path: [:0]const u8,
    texture_db: *const asset.TextureDatabase,
) !void {
    var paths: std.ArrayList([:0]const u8) = .empty;
    defer asset.freeFileList(gpa, &paths);
    try asset.getFileListFromFolder(gpa, &paths, folder_path, ".json", true);
    if (paths.items.len == 0) {
        return error.NoStoryEventDefinitions;
    }

    const original_len = result.items.len;
    errdefer {
        for (result.items[original_len..]) |*event| {
            event.deinit();
        }
        result.shrinkRetainingCapacity(original_len);
    }
    for (paths.items) |path| {
        const source = rl.loadFileText(path);
        defer rl.unloadFileText(source);
        var story_data = try StoryEvent.fromJson(gpa, source, texture_db);
        errdefer story_data.deinit();
        try result.append(gpa, story_data);
    }
    std.mem.sort(StoryEvent, result.items, {}, struct {
        fn lessThan(_: void, a: StoryEvent, b: StoryEvent) bool {
            return a.story_event_id < b.story_event_id;
        }
    }.lessThan);
}

pub fn updateUnlockedEventCount(events: []const StoryEvent, player_state: *player.PlayerState) usize {
    if (player_state.unlocked_stories >= events.len) {
        return events.len;
    }

    const curr_progressing_story = events[player_state.unlocked_stories];

    if (player_state.story_progress >= curr_progressing_story.progress_required) {
        _ = player_state.consumeStoryProgress(&curr_progressing_story);
        return player_state.unlocked_stories + 1;
    }
    return player_state.unlocked_stories;
}

pub const StoryEventProgress = struct {
    const Self = @This();
    progress: f32,
    story_event: *StoryEvent,
    index: usize,

    pub fn init(story_event: *StoryEvent, progress: f32, index: usize) Self {
        return .{
            .progress = progress,
            .story_event = story_event,
            .index = index,
        };
    }

    pub fn progressRatio(self: *const Self) f32 {
        // std.debug.print("{},{}\n", .{ self.progress, self.story_event.progress_required });
        return self.progress / self.story_event.progress_required;
    }
};
