const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("platform/win32.zig");
const x11 = @import("platform/x11.zig");
const rl = @import("raylib");
const asset = @import("asset.zig");
const res = @import("app_types.zig");
const helper = @import("helper.zig");
const ui = @import("ui.zig");
const item = @import("item.zig");
const story = @import("story.zig");
const player = @import("player.zig");
const animation = @import("animation.zig");
const Vehicle = @import("vehicle.zig").Vehicle;
const Scene = @import("scene.zig").Scene;

pub fn getWorkArea() ?rl.Rectangle {
    switch (builtin.os.tag) {
        .windows => {
            // https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-systemparametersinfow
            const SPI_GETWORKAREA = 0x0030;
            const WORKRECT = extern struct { left: i32, top: i32, right: i32, bottom: i32 };
            var wa: WORKRECT = undefined;

            if (win32.SystemParametersInfoW(SPI_GETWORKAREA, 0, &wa, 0) == 0) {
                return null;
            }
            return .init(@floatFromInt(wa.left), @floatFromInt(wa.top), @floatFromInt(wa.right - wa.left), @floatFromInt(wa.bottom - wa.top));
        },
        .linux => {
            const x_display: *x11.Display = x11.glfwGetX11Display() orelse return null;

            const work_area: [4]c_ulong = x11.getWorkArea(x_display) orelse .{ 0, 0, 1920, 1080 };
            std.debug.print("X11 work area: ({}, {}, {}, {})", .{ work_area[0], work_area[1], work_area[2], work_area[3] });

            return .init(
                @floatFromInt(work_area[0]),
                @floatFromInt(work_area[1]),
                @floatFromInt(work_area[2]),
                @floatFromInt(work_area[3]),
            );
        },
        else => @compileError("Unsupported OS, only Windows and Linux (X11) are supported."),
    }
}

// Configuration uses the caller's arena so copied strings and slices outlive
// the temporary JSON parser and can be released together on shutdown.
fn copyDefinition(comptime T: type, gpa: std.mem.Allocator, value: T) !T {
    switch (@typeInfo(T)) {
        .pointer => |ptr| {
            if (ptr.size != .slice) @compileError("Expected a definition slice");
            const result = if (ptr.sentinel() != null)
                try gpa.allocSentinel(ptr.child, value.len, ptr.sentinel().?)
            else
                try gpa.alloc(ptr.child, value.len);
            for (value, 0..) |entry, i| result[i] = try copyDefinition(ptr.child, gpa, entry);
            return result;
        },
        .@"struct" => {
            var result: T = undefined;
            inline for (@typeInfo(T).@"struct".field_names, @typeInfo(T).@"struct".field_types) |name, Field| {
                @field(result, name) = try copyDefinition(Field, gpa, @field(value, name));
            }
            return result;
        },
        else => return value,
    }
}

fn definitionFromJson(comptime T: type, gpa: std.mem.Allocator, source: []const u8) !T {
    const parsed = try std.json.parseFromSlice(T, gpa, source, .{});
    defer parsed.deinit();
    return copyDefinition(T, gpa, parsed.value);
}

pub fn loadJson(comptime T: type, gpa: std.mem.Allocator, path: [:0]const u8) !T {
    const source = rl.loadFileText(path);
    defer rl.unloadFileText(source);
    return T.fromJson(gpa, source) catch |err| {
        std.log.err("Could not load {s}: {s}", .{ path, @errorName(err) });
        return err;
    };
}

pub fn color(rgba: [4]u8) rl.Color {
    return .init(rgba[0], rgba[1], rgba[2], rgba[3]);
}

pub const Manifest = struct {
    ref_canvas_width: f32,
    window_topmost: bool,
    window_title: [:0]const u8,
    target_fps: i32,
    random_seed: u64,
    initial_player_state: player.PlayerState,
    object_texture_paths: [:0]const u8,
    parallax_texture_paths: [:0]const u8,
    block_texture_paths: [:0]const u8,
    collectible_texture_paths: [:0]const u8,
    inventory_texture_paths: [:0]const u8,
    story_illustration_texture_paths: [:0]const u8,
    collectible_data_path: [:0]const u8,
    inventory_data_path: [:0]const u8,
    story_path: [:0]const u8,
    vehicle_config_path: [:0]const u8,
    parallax_config_path: [:0]const u8,
    objects_config_path: [:0]const u8,
    music_config_path: [:0]const u8,
    player_config_path: [:0]const u8,
    theme_config_path: [:0]const u8,
    ui_hover_text_config_path: [:0]const u8,
    scene: SceneConfig,

    pub fn fromJson(gpa: std.mem.Allocator, source: []const u8) !Manifest {
        const result = try definitionFromJson(Manifest, gpa, source);
        if (!std.math.isFinite(result.ref_canvas_width) or result.ref_canvas_width <= 0 or result.target_fps <= 0)
            return error.InvalidWindowConfig;
        try result.scene.validate();
        return result;
    }
};

pub const SceneConfig = struct {
    min_entity_count_per_block: usize,
    max_entity_count_per_block: usize,
    stratified_cells_x: usize,
    stratified_cells_y: usize,
    min_collectible_spawn_distance: f32,
    max_collectible_spawn_distance: f32,
    object_depth: struct {
        block_z_order: isize,
        background_object_z_order: isize,
        player_char_z_order: isize,
        vehicle_z_order: isize,
        foreground_object_z_order: isize,
        collectible_z_order: isize,
    },

    fn validate(self: SceneConfig) !void {
        if (self.min_entity_count_per_block > self.max_entity_count_per_block or
            self.stratified_cells_x == 0 or self.stratified_cells_y == 0)
            return error.InvalidSceneConfig;
        try validateSpawnDistance(self.min_collectible_spawn_distance, self.max_collectible_spawn_distance);
    }
};

fn validateSpawnDistance(min: f32, max: f32) !void {
    if (!std.math.isFinite(min) or !std.math.isFinite(max) or min <= 0 or max < min)
        return error.InvalidSpawnDistance;
}

pub const VehicleConfig = struct {
    move_speed: f32,
    vehicle_y_offset: f32,
    fuel_reduce_speed: f32,
    fuel_per_input: f32,
    fuel_per_held_input: f32,
    max_speed_fuel_threshold: f32,
    wheel_separation: f32,
    wheel_lifting_y: f32,
    wheel_center_offset_x: f32,
    car_texture_path: [:0]const u8,
    car_tint: [4]u8,
    wheel_tint: [4]u8,
    wheel_anim_config_path: [:0]const u8,

    pub fn fromJson(gpa: std.mem.Allocator, source: []const u8) !VehicleConfig {
        return definitionFromJson(VehicleConfig, gpa, source);
    }
};

pub const PlayerConfig = struct {
    player_anim_config_path: [:0]const u8,
    player_ground_offset: f32,
    player_tint: [4]u8,

    pub fn fromJson(gpa: std.mem.Allocator, source: []const u8) !PlayerConfig {
        return definitionFromJson(PlayerConfig, gpa, source);
    }
};

pub const AnimationConfig = struct {
    spritesheet_path: [:0]const u8,
    spritesheet_config: asset.SpritesheetConfig,
    clips: []const Clip,
    default_clip_tag: [:0]const u8,

    pub const Clip = struct {
        tag: [:0]const u8,
        start_cell_x: usize,
        start_cell_y: usize,
        end_cell_x: usize,
        end_cell_y: usize,
        frame_per_sec: f32,
        loop: bool,

        fn config(self: Clip) animation.AnimationClipConfig {
            return .init(self.start_cell_x, self.start_cell_y, self.end_cell_x, self.end_cell_y, self.frame_per_sec, self.loop);
        }
    };

    pub fn fromJson(gpa: std.mem.Allocator, source: []const u8) !AnimationConfig {
        const result = try definitionFromJson(AnimationConfig, gpa, source);
        const sheet = result.spritesheet_config;
        if (sheet.rows == 0 or sheet.cols == 0) return error.InvalidSpritesheet;
        var found_default = false;
        for (result.clips, 0..) |clip, i| {
            if (clip.end_cell_x < clip.start_cell_x or clip.end_cell_y < clip.start_cell_y or
                clip.end_cell_x >= sheet.cols or clip.end_cell_y >= sheet.rows or
                !std.math.isFinite(clip.frame_per_sec) or clip.frame_per_sec <= 0)
                return error.InvalidAnimationClip;
            for (result.clips[0..i]) |existing| {
                if (std.mem.eql(u8, existing.tag, clip.tag)) return error.DuplicateAnimationClip;
            }
            found_default = found_default or std.mem.eql(u8, clip.tag, result.default_clip_tag);
        }
        if (!found_default) return error.ClipTagNotFound;
        return result;
    }

    pub fn createImage(self: AnimationConfig, gpa: std.mem.Allocator, texture_db: *asset.TextureDatabase, tint: rl.Color) !animation.AnimatedImage {
        const id = try texture_db.getOrLoadTextureByPath(self.spritesheet_path, .bottom_center, .point);
        var image: animation.AnimatedImage = .init(gpa, .init(id, false, tint, self.spritesheet_config));
        errdefer image.deinit();
        for (self.clips) |clip| try image.addClip(clip.tag, clip.config());
        try image.startNewAnimation(self.default_clip_tag);
        return image;
    }
};

fn copyWeights(gpa: std.mem.Allocator, weights: std.json.ArrayHashMap(f32)) !std.StringHashMap(f32) {
    var result: std.StringHashMap(f32) = .init(gpa);
    errdefer result.deinit();
    for (weights.map.keys(), weights.map.values()) |path, weight| {
        if (!std.math.isFinite(weight) or weight < 0) return error.InvalidTextureWeight;
        try result.put(try gpa.dupe(u8, path), weight);
    }
    return result;
}

pub const ObjectsConfig = struct {
    weights: std.StringHashMap(f32),

    pub fn fromJson(gpa: std.mem.Allocator, source: []const u8) !ObjectsConfig {
        const Definition = struct { weights: std.json.ArrayHashMap(f32) };
        const parsed = try std.json.parseFromSlice(Definition, gpa, source, .{});
        defer parsed.deinit();
        return .{ .weights = try copyWeights(gpa, parsed.value.weights) };
    }
};

pub const ParallaxConfig = struct {
    weights: std.StringHashMap(f32),
    layers: []const Layer,

    pub const Layer = struct {
        id: usize,
        min_spawn_dist: f32,
        max_spawn_dist: f32,
        z_order: isize,
        parallax_ratio: f32,
        color: [4]u8,
    };

    pub fn fromJson(gpa: std.mem.Allocator, source: []const u8) !ParallaxConfig {
        const Definition = struct { weights: std.json.ArrayHashMap(f32), layers: []const Layer };
        const parsed = try std.json.parseFromSlice(Definition, gpa, source, .{});
        defer parsed.deinit();
        for (parsed.value.layers) |layer| try validateSpawnDistance(layer.min_spawn_dist, layer.max_spawn_dist);
        return .{
            .weights = try copyWeights(gpa, parsed.value.weights),
            .layers = try copyDefinition([]const Layer, gpa, parsed.value.layers),
        };
    }
};

pub const MusicConfig = struct {
    default_track: [:0]const u8,

    pub fn fromJson(gpa: std.mem.Allocator, source: []const u8) !MusicConfig {
        return definitionFromJson(MusicConfig, gpa, source);
    }
};

pub const MusicTrack = struct {
    title: [:0]const u8,
    volume: f32,
    audio_pan: f32,
    path: [:0]const u8,

    pub fn fromJson(gpa: std.mem.Allocator, source: []const u8) !MusicTrack {
        return definitionFromJson(MusicTrack, gpa, source);
    }

    pub fn play(self: MusicTrack) !rl.Music {
        const music = try rl.loadMusicStream(self.path);
        rl.setMusicPan(music, self.audio_pan);
        rl.setMusicVolume(music, self.volume);
        rl.playMusicStream(music);
        return music;
    }
};

pub const HoverTexts = struct {
    texts: std.StringHashMap([:0]const u8),

    pub fn fromJson(gpa: std.mem.Allocator, source: []const u8) !HoverTexts {
        const parsed = try std.json.parseFromSlice(std.json.ArrayHashMap([:0]const u8), gpa, source, .{});
        defer parsed.deinit();
        var texts: std.StringHashMap([:0]const u8) = .init(gpa);
        errdefer texts.deinit();
        for (parsed.value.map.keys(), parsed.value.map.values()) |key, value| {
            try texts.put(try gpa.dupe(u8, key), try gpa.dupeSentinel(u8, value, 0));
        }
        return .{ .texts = texts };
    }
};

pub const Configuration = struct {
    manifest: Manifest,
    vehicle: VehicleConfig,
    player: PlayerConfig,
    player_animation: AnimationConfig,
    wheel_animation: AnimationConfig,
    objects: ObjectsConfig,
    parallax: ParallaxConfig,
    music: MusicTrack,
    theme: ui.Theme,
    hover_texts: HoverTexts,

    /// All configuration allocations belong to the caller's arena.
    pub fn load(gpa: std.mem.Allocator, manifest_path: [:0]const u8) !Configuration {
        const manifest = try loadJson(Manifest, gpa, manifest_path);
        const vehicle = try loadJson(VehicleConfig, gpa, manifest.vehicle_config_path);
        const character = try loadJson(PlayerConfig, gpa, manifest.player_config_path);
        const music = try loadJson(MusicConfig, gpa, manifest.music_config_path);
        return .{
            .manifest = manifest,
            .vehicle = vehicle,
            .player = character,
            .player_animation = try loadJson(AnimationConfig, gpa, character.player_anim_config_path),
            .wheel_animation = try loadJson(AnimationConfig, gpa, vehicle.wheel_anim_config_path),
            .objects = try loadJson(ObjectsConfig, gpa, manifest.objects_config_path),
            .parallax = try loadJson(ParallaxConfig, gpa, manifest.parallax_config_path),
            .music = try loadJson(MusicTrack, gpa, music.default_track),
            .theme = try loadJson(ui.Theme, gpa, manifest.theme_config_path),
            .hover_texts = try loadJson(HoverTexts, gpa, manifest.ui_hover_text_config_path),
        };
    }
};

pub const GameData = struct {
    gpa: std.mem.Allocator,
    asset_db: asset.AssetDatabase,
    texture_paths: std.ArrayList([:0]const u8) = .empty,
    object_texture_ids: std.ArrayList(res.TextureId) = .empty,
    parallax_texture_ids: std.ArrayList(res.TextureId) = .empty,
    block_texture_ids: std.ArrayList(res.TextureId) = .empty,
    object_weight_cumsum: std.ArrayList(f32) = .empty,
    parallax_weight_cumsum: std.ArrayList(f32) = .empty,
    collectible_items: std.ArrayList(item.CollectibleItem) = .empty,
    collectible_weight_cumsum: std.ArrayList(f32) = .empty,
    inventory_items: std.ArrayList(item.InventoryItem) = .empty,
    story_events: std.ArrayList(story.StoryEvent) = .empty,

    pub fn init(gpa: std.mem.Allocator, config: *const Configuration) !GameData {
        var data: GameData = .{ .gpa = gpa, .asset_db = .init(.init(gpa)) };
        errdefer data.deinit();
        const manifest = config.manifest;
        try data.loadTextures(manifest.object_texture_paths, .bottom_center, .point, &data.object_texture_ids);
        try data.loadTextures(manifest.parallax_texture_paths, .bottom_center, .point, &data.parallax_texture_ids);
        try data.loadTextures(manifest.block_texture_paths, .top_left, .point, &data.block_texture_ids);
        try data.loadTextures(manifest.collectible_texture_paths, .bottom_center, .point, null);
        try data.loadTextures(manifest.inventory_texture_paths, .top_left, .point, null);
        try data.loadTextures(manifest.story_illustration_texture_paths, .top_left, .bilinear, null);
        if (data.block_texture_ids.items.len == 0) return error.NoBlockTextures;
        try data.buildWeights(&data.object_weight_cumsum, &data.object_texture_ids, &config.objects.weights);
        try data.buildWeights(&data.parallax_weight_cumsum, &data.parallax_texture_ids, &config.parallax.weights);
        try item.loadCollectibleItemsFromFolder(gpa, &data.collectible_items, &data.asset_db.texture_db, manifest.collectible_data_path);
        var total: f32 = 0;
        for (data.collectible_items.items) |collectible| {
            total += collectible.random_weight;
            try data.collectible_weight_cumsum.append(gpa, total);
        }
        if (!std.math.isFinite(total) or total <= 0) return error.InvalidItemWeights;
        try item.loadInventoryItemsFromFolder(gpa, &data.inventory_items, &data.asset_db.texture_db, manifest.inventory_data_path);
        std.mem.sort(item.InventoryItem, data.inventory_items.items, {}, struct {
            fn lessThan(_: void, a: item.InventoryItem, b: item.InventoryItem) bool {
                return a.item_id < b.item_id;
            }
        }.lessThan);
        try story.loadStoryEventsFromFolder(gpa, &data.story_events, manifest.story_path, &data.asset_db.texture_db);
        return data;
    }

    pub fn deinit(self: *GameData) void {
        for (self.inventory_items.items) |*entry| entry.deinit();
        for (self.story_events.items) |*entry| entry.deinit();
        self.inventory_items.deinit(self.gpa);
        self.story_events.deinit(self.gpa);
        self.collectible_items.deinit(self.gpa);
        self.collectible_weight_cumsum.deinit(self.gpa);
        self.object_weight_cumsum.deinit(self.gpa);
        self.parallax_weight_cumsum.deinit(self.gpa);
        self.object_texture_ids.deinit(self.gpa);
        self.parallax_texture_ids.deinit(self.gpa);
        self.block_texture_ids.deinit(self.gpa);
        self.asset_db.deinit();
        asset.freeFileList(self.gpa, &self.texture_paths);
    }

    fn loadTextures(self: *GameData, path: [:0]const u8, pivot: asset.Pivot, filter: rl.TextureFilter, ids: ?*std.ArrayList(res.TextureId)) !void {
        const start = self.texture_paths.items.len;
        try asset.getFileListFromFolder(self.gpa, &self.texture_paths, path, ".png;.jpg", true);
        for (self.texture_paths.items[start..]) |texture_path| {
            const id = try self.asset_db.texture_db.getOrLoadTextureByPath(texture_path, pivot, filter);
            if (ids) |result| try result.append(self.gpa, id);
        }
    }

    fn buildWeights(self: *GameData, result: *std.ArrayList(f32), ids: *const std.ArrayList(res.TextureId), weights: *const std.StringHashMap(f32)) !void {
        for (ids.items) |id| {
            const texture = try self.asset_db.texture_db.getTextureById(id);
            if (!weights.contains(texture.path)) {
                std.log.err("Missing texture weight: {s}", .{texture.path});
                return error.MissingTextureWeight;
            }
        }
        try helper.buildTextureCumsum(self.gpa, result, &self.asset_db.texture_db, ids, weights);
        const total = result.last() orelse 0;
        if (!std.math.isFinite(total) or total <= 0) return error.InvalidTextureWeights;
    }

    pub fn blockSize(self: *const GameData) !rl.Vector2 {
        const block = try self.asset_db.texture_db.getTextureById(self.block_texture_ids.items[0]);
        return .init(@floatFromInt(block.texture.width), @floatFromInt(block.texture.height));
    }
};

pub fn initScene(gpa: std.mem.Allocator, config: *const Configuration, data: *GameData, size: rl.Vector2, rand: std.Random) !Scene {
    const block_size = try data.blockSize();
    const settings = config.manifest.scene;
    var scene: Scene = .init(
        gpa,
        size.y - block_size.y,
        size.x,
        size.y,
        settings.min_entity_count_per_block,
        settings.max_entity_count_per_block,
        helper.randRangef(rand, settings.min_collectible_spawn_distance, settings.max_collectible_spawn_distance),
        settings.min_collectible_spawn_distance,
        settings.max_collectible_spawn_distance,
        settings.stratified_cells_x,
        settings.stratified_cells_y,
    );
    errdefer scene.deinit();
    for (config.parallax.layers) |layer| {
        try scene.addParallaxLayer(.init(
            layer.parallax_ratio,
            helper.randRangef(rand, layer.min_spawn_dist, layer.max_spawn_dist),
            layer.min_spawn_dist,
            layer.max_spawn_dist,
            &data.parallax_texture_ids,
            &data.parallax_weight_cumsum,
            color(layer.color),
            layer.z_order,
        ));
    }
    const depth = settings.object_depth;
    try scene.setupBlocks(rand, block_size, &data.asset_db.texture_db, &data.block_texture_ids, &data.object_texture_ids, &data.object_weight_cumsum, .{
        .vehicle_y = size.y - block_size.y + config.vehicle.vehicle_y_offset,
        .background_z_order = depth.background_object_z_order,
        .foreground_z_order = depth.foreground_object_z_order,
        .collectible_z_order = depth.collectible_z_order,
    });
    try scene.preSpawn(rand, &data.asset_db.texture_db);
    return scene;
}

pub fn initCharacter(gpa: std.mem.Allocator, config: *const Configuration, data: *GameData, size: rl.Vector2) !player.Character {
    const block_size = try data.blockSize();
    const vehicle_id = try data.asset_db.texture_db.getOrLoadTextureByPath(config.vehicle.car_texture_path, .bottom_center, .point);
    const vehicle_texture = try data.asset_db.texture_db.getTextureById(vehicle_id);
    const image = try config.player_animation.createImage(gpa, &data.asset_db.texture_db, color(config.player.player_tint));
    return .init(
        image,
        .init(size.x / 2, size.y - block_size.y - config.player.player_ground_offset),
        .init(
            size.x / 2,
            size.y - block_size.y + config.vehicle.vehicle_y_offset,
            @as(f32, @floatFromInt(vehicle_texture.texture.width)) / 2,
            @as(f32, @floatFromInt(vehicle_texture.texture.height)) / 2,
        ),
    );
}

pub fn initVehicle(gpa: std.mem.Allocator, config: *const Configuration, data: *GameData, size: rl.Vector2, state: *player.PlayerState, character: *player.Character) !Vehicle {
    const settings = config.vehicle;
    const block_size = try data.blockSize();
    const id = try data.asset_db.texture_db.getOrLoadTextureByPath(settings.car_texture_path, .bottom_center, .point);
    const image = try config.wheel_animation.createImage(gpa, &data.asset_db.texture_db, color(settings.wheel_tint));
    return .init(
        settings.move_speed,
        .init(size.x / 2, size.y - block_size.y + settings.vehicle_y_offset),
        &state.fuel,
        settings.fuel_reduce_speed,
        settings.max_speed_fuel_threshold,
        .init(id, false, color(settings.car_tint), null),
        image,
        character,
        settings.wheel_separation,
        settings.wheel_lifting_y,
        settings.wheel_center_offset_x,
    );
}

pub fn loadFonts(theme: *const ui.Theme) !ui.Theme.Fonts {
    const body_size = ui.rem2Px(theme.body_font_size_rem, theme.root_font_size);
    const script_size = ui.rem2Px(theme.script_font_size_rem, theme.root_font_size);
    const title_size = ui.rem2Px(theme.script_title_font_size_rem, theme.root_font_size);
    const body = try rl.loadFontEx(theme.body_font_path, @intFromFloat(body_size), null);
    errdefer rl.unloadFont(body);
    const script = try rl.loadFontEx(theme.script_font_path, @intFromFloat(script_size), null);
    errdefer rl.unloadFont(script);
    const title = try rl.loadFontEx(theme.script_title_font_path, @intFromFloat(title_size), null);
    return .{
        .body_font = body,
        .script_font = script,
        .script_title_font = title,
        .body_font_size = body_size,
        .body_font_spacing = ui.rem2Px(theme.body_font_spacing_rem, theme.root_font_size),
        .script_font_size = script_size,
        .script_font_spacing = ui.rem2Px(theme.script_font_spacing_rem, theme.root_font_size),
        .script_title_font_size = title_size,
        .script_title_font_spacing = ui.rem2Px(theme.script_title_font_spacing_rem, theme.root_font_size),
    };
}

test "manifest loads configuration and game definitions without a graphics context" {
    // Zig uses stdout for its test protocol; raylib file-loading logs use stdout too.
    rl.setTraceLogLevel(.none);
    defer rl.setTraceLogLevel(.info);
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const config = try Configuration.load(arena.allocator(), "assets/manifest.json");
    const manifest = config.manifest;
    try testing.expect(std.mem.startsWith(u8, manifest.ui_hover_text_config_path, "assets/misc/"));
    try testing.expect(config.hover_texts.texts.contains("player_character"));
    try testing.expect(rl.fileExists(config.music.path));
    try testing.expect(rl.fileExists(config.vehicle.car_texture_path));
    try testing.expect(rl.fileExists(config.player_animation.spritesheet_path));
    try testing.expect(rl.fileExists(config.wheel_animation.spritesheet_path));
    try testing.expect(rl.fileExists(config.theme.body_font_path));
    try testing.expect(rl.fileExists(config.theme.script_font_path));
    try testing.expect(rl.fileExists(config.theme.script_title_font_path));

    var data: GameData = .{ .gpa = testing.allocator, .asset_db = .init(.init(testing.allocator)) };
    defer data.deinit();
    for ([_][:0]const u8{
        manifest.collectible_texture_paths,
        manifest.inventory_texture_paths,
        manifest.story_illustration_texture_paths,
    }) |folder| {
        try asset.getFileListFromFolder(testing.allocator, &data.texture_paths, folder, ".png;.jpg", true);
    }
    for (data.texture_paths.items, 0..) |path, id| {
        try data.asset_db.texture_db.already_loaded.put(path, id);
    }
    try item.loadCollectibleItemsFromFolder(testing.allocator, &data.collectible_items, &data.asset_db.texture_db, manifest.collectible_data_path);
    try item.loadInventoryItemsFromFolder(testing.allocator, &data.inventory_items, &data.asset_db.texture_db, manifest.inventory_data_path);
    try story.loadStoryEventsFromFolder(testing.allocator, &data.story_events, manifest.story_path, &data.asset_db.texture_db);
    try testing.expect(data.collectible_items.items.len > 0);
    try testing.expect(data.inventory_items.items.len > 0);
    try testing.expect(data.story_events.items.len > 0);
    for (data.story_events.items, 0..) |event, index| {
        if (index > 0) try testing.expect(event.story_event_id > data.story_events.items[index - 1].story_event_id);
    }
}

test "configuration owns strings after the source and parser are released" {
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const source = try testing.allocator.dupe(u8,
        \\{"spritesheet_path":"custom.png","spritesheet_config":{"rows":1,"cols":1},
        \\"clips":[{"tag":"custom","start_cell_x":0,"start_cell_y":0,"end_cell_x":0,
        \\"end_cell_y":0,"frame_per_sec":2,"loop":true}],"default_clip_tag":"custom"}
    );
    const config = try AnimationConfig.fromJson(arena.allocator(), source);
    @memset(source, 'x');
    testing.allocator.free(source);
    try testing.expectEqualStrings("custom.png", config.spritesheet_path);
    try testing.expectEqualStrings("custom", config.clips[0].tag);
    try testing.expectEqualStrings("custom", config.default_clip_tag);
}

test "configuration rejects missing manifest entries and invalid data" {
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    try testing.expectError(error.MissingField, Manifest.fromJson(gpa, "{}"));
    try testing.expectError(error.InvalidTextureWeight, ObjectsConfig.fromJson(gpa,
        \\{"weights":{"custom.png":-1}}
    ));
    try testing.expectError(error.InvalidSpawnDistance, ParallaxConfig.fromJson(gpa,
        \\{"weights":{"custom.png":1},"layers":[{"id":0,"min_spawn_dist":10,
        \\"max_spawn_dist":5,"z_order":-1,"parallax_ratio":0.5,"color":[1,2,3,255]}]}
    ));
    try testing.expectError(error.InvalidAnimationClip, AnimationConfig.fromJson(gpa,
        \\{"spritesheet_path":"custom.png","spritesheet_config":{"rows":1,"cols":1},
        \\"clips":[{"tag":"idle","start_cell_x":0,"start_cell_y":0,"end_cell_x":1,
        \\"end_cell_y":0,"frame_per_sec":2,"loop":true}],"default_clip_tag":"idle"}
    ));
    try testing.expectError(error.ClipTagNotFound, AnimationConfig.fromJson(gpa,
        \\{"spritesheet_path":"custom.png","spritesheet_config":{"rows":1,"cols":1},
        \\"clips":[],"default_clip_tag":"missing"}
    ));
}
