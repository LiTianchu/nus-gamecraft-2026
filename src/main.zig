const std = @import("std");
const builtin = @import("builtin");
const rl = @import("raylib");
pub const app_types = @import("app_types.zig");
pub const asset = @import("asset.zig");
pub const renderer = @import("renderer.zig");
pub const animation = @import("animation.zig");
pub const ui = @import("ui.zig");
pub const helper = @import("helper.zig");
pub const player = @import("player.zig");
pub const item = @import("item.zig");
pub const story = @import("story.zig");
const res = app_types;
const render = renderer;
const anim = animation;
const save = @import("save.zig");
const pstat = @import("panel/player_status.zig");
const panel = @import("panel/panel_common.zig");
const story_panel = @import("panel/story_panel.zig");
const confirm_box = @import("panel/confirm_box.zig");
const motion = @import("motion.zig");
const win32 = @import("platform/win32.zig");
const x11 = @import("platform/x11.zig");
const Vehicle = @import("vehicle.zig").Vehicle;
const Scene = @import("scene.zig").Scene;

// App close control
var player_want_close: bool = false;
var game_running: bool = true;

// System
const lstn = switch (builtin.os.tag) {
    .windows => @import("platform/windows_listener.zig"),
    .linux => @import("platform/linux_listener.zig"),
    else => @panic("Unsupported OS, only Windows and Linux (X11) are supported."),
};

fn getWorkArea() ?rl.Rectangle {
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

fn closeExitConfirmation() void {
    player_want_close = false;
}

fn closeApp() void {
    game_running = false;
}

pub fn main(init: std.process.Init) anyerror!void {

    // Initialize global resources ===================
    const gpa = init.gpa;
    const seed: usize = 69;
    var prng = std.Random.DefaultPrng.init(seed);
    const rand: std.Random = prng.random();
    var player_state: player.PlayerState = .init(1.0, 1.0, 1.0, 1.0, 5, 0, 0);
    var time_passed: f32 = 0.0;
    var save_store: ?save.Store = save.Store.init(gpa, init.io, init.environ_map) catch |err| blk: {
        std.log.warn("Could not open save folder: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (save_store) |*store| {
        store.deinit();
    };
    if (save_store) |*store| {
        if (store.load() catch |err| blk: {
            std.log.warn("Could not restore save: {s}", .{@errorName(err)});
            break :blk null;
        }) |snapshot| {
            player_state = snapshot.player_state;
            time_passed = snapshot.time_passed;
        }
    }
    var time_since_save: f32 = 0;

    rl.setConfigFlags(.{
        .window_transparent = true,
        .window_undecorated = true,
        .window_topmost = true,
        .window_mouse_passthrough = false,
    });

    rl.initWindow(800, 450, "Desktop Companion");

    rl.setTargetFPS(60); // Set our game to run at 60 frames-per-second
    defer rl.closeWindow(); // Close window and OpenGL context
    // End initialize global resources ==========================

    // Compute display size ======================
    const monitor = rl.getCurrentMonitor();
    const monitor_pos = rl.getMonitorPosition(monitor);
    const screen_width = rl.getMonitorWidth(monitor);
    const work_area = getWorkArea() orelse rl.Rectangle.init(0, 0, 1920, 1080);
    std.debug.print("Work Area Rectangle: ({}, {}, {}, {})\n", .{ work_area.x, work_area.y, work_area.width, work_area.height });
    const screen_height: i32 = @trunc(work_area.height);

    const screen_width_f: f32 = @floatFromInt(screen_width);
    const screen_height_f: f32 = @floatFromInt(screen_height);
    // Keep pixels square at an integer scale, adapting the canvas to the display.
    const scale = @max(1.0, @floor(screen_width_f / 640.0));
    const render_texture_size = rl.Vector2.init(
        @ceil(screen_width_f / scale),
        @ceil(screen_height_f / scale),
    );
    rl.setWindowPosition(@intFromFloat(monitor_pos.x), @intFromFloat(monitor_pos.y));
    rl.setWindowSize(screen_width, screen_height);
    // End compute display size ======================

    // Loading and enabling music tracks ============================
    rl.initAudioDevice();
    defer rl.closeAudioDevice();
    const music_track: rl.Music = try rl.loadMusicStream("assets/music/LofiLoop.ogg");
    defer rl.unloadMusicStream(music_track);
    rl.playMusicStream(music_track);

    const music_pan: f32 = 0.0; // Default audio pan center [-1.0f..1.0f]
    rl.setMusicPan(music_track, music_pan);

    const volume: f32 = 0.8; // Default audio volume [0.0f..1.0f]
    rl.setMusicVolume(music_track, volume);
    // End Loading and enabling music tracks =======================

    std.debug.print("Begin game loop...", .{});
    var was_key_down = false;
    var prev_input_time: f32 = 0.0;

    // Loading and caching scene textures =======================
    var object_texture_paths: std.ArrayList([:0]const u8) = .empty;
    var parallax_texture_paths: std.ArrayList([:0]const u8) = .empty;
    var block_texture_paths: std.ArrayList([:0]const u8) = .empty;
    var collectible_texture_paths: std.ArrayList([:0]const u8) = .empty;
    var inventory_texture_paths: std.ArrayList([:0]const u8) = .empty;
    var story_illustration_texture_paths: std.ArrayList([:0]const u8) = .empty;

    defer asset.freeFileList(gpa, &object_texture_paths);
    defer asset.freeFileList(gpa, &parallax_texture_paths);
    defer asset.freeFileList(gpa, &block_texture_paths);
    defer asset.freeFileList(gpa, &collectible_texture_paths);
    defer asset.freeFileList(gpa, &inventory_texture_paths);
    defer asset.freeFileList(gpa, &story_illustration_texture_paths);

    try asset.getFileListFromFolder(gpa, &object_texture_paths, "assets/objects", ".png;.jpg", true);
    try asset.getFileListFromFolder(gpa, &parallax_texture_paths, "assets/parallax", ".png;.jpg", true);
    try asset.getFileListFromFolder(gpa, &block_texture_paths, "assets/blocks", ".png;.jpg", true);
    try asset.getFileListFromFolder(gpa, &collectible_texture_paths, "assets/collectibles", ".png;.jpg", true);
    try asset.getFileListFromFolder(gpa, &inventory_texture_paths, "assets/inventory", ".png;.jpg", true);
    try asset.getFileListFromFolder(gpa, &story_illustration_texture_paths, "assets/story/illustrations", ".png;.jpg", true);

    var asset_db = asset.AssetDatabase.init(asset.TextureDatabase.init(gpa));
    defer asset_db.deinit();

    var object_texture_ids: std.ArrayList(res.TextureId) = .empty;
    var parallax_texture_ids: std.ArrayList(res.TextureId) = .empty;
    var block_texture_ids: std.ArrayList(res.TextureId) = .empty;
    defer object_texture_ids.deinit(gpa);
    defer parallax_texture_ids.deinit(gpa);
    defer block_texture_ids.deinit(gpa);

    try asset_db.texture_db.getOrLoadTexturesByPaths(
        gpa,
        &object_texture_ids,
        &object_texture_paths,
        asset.Pivot.bottom_center,
        .point,
    );

    try asset_db.texture_db.getOrLoadTexturesByPaths(
        gpa,
        &parallax_texture_ids,
        &parallax_texture_paths,
        asset.Pivot.bottom_center,
        .point,
    );

    try asset_db.texture_db.getOrLoadTexturesByPaths(
        gpa,
        &block_texture_ids,
        &block_texture_paths,
        asset.Pivot.top_left,
        .point,
    );

    for (collectible_texture_paths.items) |path| {
        _ = try asset_db.texture_db.getOrLoadTextureByPath(path, asset.Pivot.bottom_center, .point);
    }

    for (inventory_texture_paths.items) |path| {
        _ = try asset_db.texture_db.getOrLoadTextureByPath(path, asset.Pivot.top_left, .point);
    }

    for (story_illustration_texture_paths.items) |path| {
        _ = try asset_db.texture_db.getOrLoadTextureByPath(path, asset.Pivot.top_left, .bilinear);
    }
    // End loading and caching scene textures =======================

    // Build Random Weights Cumsum Array =========================
    var object_weight: std.StringHashMap(f32) = .init(gpa);
    defer object_weight.deinit();
    try object_weight.put("assets/objects/bench_a.png", 1);
    try object_weight.put("assets/objects/bench_destroyed_a.png", 1);
    try object_weight.put("assets/objects/bush_a.png", 3);
    try object_weight.put("assets/objects/bush_b.png", 3);
    try object_weight.put("assets/objects/flower_light_yellow_a.png", 5);
    try object_weight.put("assets/objects/flower_purple_a.png", 5);
    try object_weight.put("assets/objects/grass_a.png", 10);
    try object_weight.put("assets/objects/grass_b.png", 10);
    try object_weight.put("assets/objects/grass_c.png", 10);
    try object_weight.put("assets/objects/lamp_a.png", 1.5);
    try object_weight.put("assets/objects/log_a.png", 2);
    try object_weight.put("assets/objects/rock_a.png", 3.5);
    try object_weight.put("assets/objects/rock_small_a.png", 8);
    try object_weight.put("assets/objects/ruin_big_a.png", 1);
    try object_weight.put("assets/objects/ruin_big_b.png", 1);
    try object_weight.put("assets/objects/ruin_a.png", 6);
    try object_weight.put("assets/objects/ruin_b.png", 6);
    try object_weight.put("assets/objects/ruin_c.png", 6);
    try object_weight.put("assets/objects/ruin_small_a.png", 6);
    try object_weight.put("assets/objects/sign_a.png", 3);
    try object_weight.put("assets/objects/tree_a.png", 15);
    try object_weight.put("assets/objects/tree_b.png", 15);
    try object_weight.put("assets/objects/tree_c.png", 15);
    try object_weight.put("assets/objects/utility_pole_a.png", 1);
    try object_weight.put("assets/objects/utility_pole_tilted_a.png", 1);
    try object_weight.put("assets/objects/vending_machine_a.png", 1);

    var object_weight_cumsum: std.ArrayList(f32) = .empty;
    defer object_weight_cumsum.deinit(gpa);
    try helper.buildTextureCumsum(
        gpa,
        &object_weight_cumsum,
        &asset_db.texture_db,
        &object_texture_ids,
        &object_weight,
    );
    std.debug.print("Object Random Weight Cumsum Total: {}\n", .{object_weight_cumsum.last() orelse 0});

    var parallax_weights: std.StringHashMap(f32) = .init(gpa);
    defer parallax_weights.deinit();
    try parallax_weights.put("assets/parallax/building_fat.png", 3);
    try parallax_weights.put("assets/parallax/building_tilted.png", 1.5);
    try parallax_weights.put("assets/parallax/tower.png", 1);
    var parallax_weight_cumsum: std.ArrayList(f32) = .empty;
    defer parallax_weight_cumsum.deinit(gpa);
    try helper.buildTextureCumsum(gpa, &parallax_weight_cumsum, &asset_db.texture_db, &parallax_texture_ids, &parallax_weights);
    std.debug.print("Parallax Random Weight Cumsum Total: {}\n", .{parallax_weight_cumsum.last() orelse 0});
    // End Build Random Weights Cumsum Array =========================

    // Initialize collectibles
    var collectible_items: std.ArrayList(item.CollectibleItem) = .empty;
    defer collectible_items.deinit(gpa);
    try item.loadCollectibleItemsFromFolder(gpa, &collectible_items, &asset_db.texture_db, "assets/collectibles/data");

    var collectible_weight_cumsum: std.ArrayList(f32) = .empty;
    defer collectible_weight_cumsum.deinit(gpa);
    var collectible_weight_total: f32 = 0;
    for (collectible_items.items) |item_data| {
        collectible_weight_total += item_data.random_weight;
        try collectible_weight_cumsum.append(gpa, collectible_weight_total);
    }
    if (!std.math.isFinite(collectible_weight_total) or collectible_weight_total <= 0) {
        return error.InvalidItemWeights;
    }
    std.debug.print("Collectible Random Weight Cumsum Total: {}\n", .{collectible_weight_cumsum.last() orelse 0});

    const min_collectible_spawn_distance = 200;
    const max_collectible_spawn_distance = 400;
    const initial_collectible_spawn_distance = helper.randRangef(rand, min_collectible_spawn_distance, max_collectible_spawn_distance);
    // End initialize collectibles

    // Initialize inventory ==================
    var inventory_items: std.ArrayList(item.InventoryItem) = .empty;
    defer inventory_items.deinit(gpa);
    try item.loadInventoryItemsFromFolder(gpa, &inventory_items, &asset_db.texture_db, "assets/inventory/data");
    std.mem.sort(item.InventoryItem, inventory_items.items, {}, struct {
        fn lessThan(_: void, a: item.InventoryItem, b: item.InventoryItem) bool {
            return a.item_id < b.item_id;
        }
    }.lessThan);

    // deinit the allocated item effects
    defer {
        for (inventory_items.items) |*it| {
            it.deinit();
        }
    }
    // End initialize inventory ================

    // Initialize story ===================
    var story_events: std.ArrayList(story.StoryEvent) = .empty;
    defer story_events.deinit(gpa);
    try story.loadStoryEventsFromFolder(gpa, &story_events, "assets/story", &asset_db.texture_db);
    defer {
        for (story_events.items) |*s| {
            s.deinit();
        }
    }
    // End initialize story
    player_state.unlocked_stories = story.updateUnlockedEventCount(story_events.items, &player_state);

    // Initialize scene ============================
    const sample_block: *asset.TextureResource = asset_db.texture_db.map.getPtr(block_texture_ids.items[0]) orelse @panic("Block texture list is empty!");
    const block_size: rl.Vector2 = rl.Vector2.init(
        @floatFromInt(sample_block.texture.width),
        @floatFromInt(sample_block.texture.height),
    );
    const scene_y: f32 = render_texture_size.y - block_size.y;
    const min_entity_count_per_block: usize = 2;
    const max_entity_count_per_block: usize = 12;
    const stratifies_cells_x: usize = 4;
    const stratifies_cells_y: usize = 2;

    var scene: Scene = Scene.init(
        gpa,
        scene_y,
        render_texture_size.x,
        render_texture_size.y,
        min_entity_count_per_block,
        max_entity_count_per_block,
        initial_collectible_spawn_distance,
        min_collectible_spawn_distance,
        max_collectible_spawn_distance,
        stratifies_cells_x,
        stratifies_cells_y,
    );
    defer scene.deinit();

    const layer1_min_spawn_dist = 80;
    const layer1_max_spawn_dist = 120;
    const layer1_z_order = -2000;
    const layer2_min_spawn_dist = 50;
    const layer2_max_spawn_dist = 85;
    const layer2_z_order = -2001;
    const layer3_min_spawn_dist = 20;
    const layer3_max_spawn_dist = 35;
    const layer3_z_order = -2002;
    try scene.addParallaxLayer(
        .init(
            0.25,
            helper.randRangef(rand, layer1_min_spawn_dist, layer1_max_spawn_dist),
            layer1_min_spawn_dist,
            layer1_max_spawn_dist,
            &parallax_texture_ids,
            &parallax_weight_cumsum,
            .init(173, 219, 205, 255),
            layer1_z_order,
        ),
    );
    try scene.addParallaxLayer(.init(
        0.5,
        helper.randRangef(rand, layer2_min_spawn_dist, layer2_max_spawn_dist),
        layer2_min_spawn_dist,
        layer2_max_spawn_dist,
        &parallax_texture_ids,
        &parallax_weight_cumsum,
        .init(208, 232, 225, 255),
        layer2_z_order,
    ));

    try scene.addParallaxLayer(.init(
        0.75,
        helper.randRangef(rand, layer3_min_spawn_dist, layer3_max_spawn_dist),
        layer3_min_spawn_dist,
        layer3_max_spawn_dist,
        &parallax_texture_ids,
        &parallax_weight_cumsum,
        .init(237, 247, 244, 255),
        layer3_z_order,
    ));

    // End initialize scene =======================

    // Vehicle Object and Player Object data ===================
    // Vehicle Object data
    const move_speed: f32 = 120;
    const vehicle_y_offset: f32 = 2.5;
    const vehicle_position: rl.Vector2 = .init(
        render_texture_size.x / 2.0,
        render_texture_size.y - block_size.y + vehicle_y_offset,
    );
    const fuel_reduce_speed: f32 = 0.02;
    const fuel_per_input: f32 = 0.03;
    const fuel_per_held_input: f32 = 0.0125;
    const max_speed_fuel_threshold: f32 = 0.25;
    const wheel_separation: f32 = 46;
    const wheel_lifting_y: f32 = 5;
    const wheel_center_offset_x: f32 = -1;
    const vehicle_texture_id = try asset_db.texture_db.getOrLoadTextureByPath(
        "assets/vehicle/car.png",
        asset.Pivot.bottom_center,
        .point,
    );
    const wheel_still_texture_id = try asset_db.texture_db.getOrLoadTextureByPath(
        "assets/vehicle/wheel_sheet.png",
        asset.Pivot.bottom_center,
        .point,
    );

    const vehicle_texture_res: *asset.TextureResource = try asset_db.texture_db.getTextureById(vehicle_texture_id);
    const vehicle_size: rl.Vector2 = .init(
        @floatFromInt(vehicle_texture_res.texture.width),
        @floatFromInt(vehicle_texture_res.texture.height),
    );

    // Player Object data
    const player_char_texture_id = try asset_db.texture_db.getOrLoadTextureByPath(
        "assets/character/character_sheet.png",
        asset.Pivot.bottom_center,
        .point,
    );
    const player_ground_offset: f32 = 17;
    const player_position: rl.Vector2 = .init(
        render_texture_size.x / 2,
        render_texture_size.y - block_size.y - player_ground_offset,
    );
    const player_collider: rl.Rectangle = .init(
        vehicle_position.x,
        vehicle_position.y,
        vehicle_size.x / 2,
        vehicle_size.y / 2,
    );
    const player_char_renderer: render.ImageRenderer = .init(
        player_char_texture_id,
        false,
        .white,
        .{
            .rows = 1,
            .cols = 18,
        },
    );
    // End Vehicle Object and Player Object data ====================

    // Initialize Player Character object
    var player_anim_image: anim.AnimatedImage = .init(gpa, player_char_renderer);
    defer player_anim_image.deinit();
    try player_anim_image.addClip("idle", .init(0, 0, 17, 0, 6, true));
    try player_anim_image.startNewAnimation("idle");
    var player_char: player.Character = .init(player_anim_image, player_position, player_collider);
    // End initialize Player Character object ==============

    // Initialize Vehicle object =========================
    // Still wheel
    const wheel_spritesheet_config: asset.SpritesheetConfig = .init(3, 3);
    const wheel_renderer: render.ImageRenderer = .init(wheel_still_texture_id, false, .white, wheel_spritesheet_config);
    var wheel_anim_image: anim.AnimatedImage = .init(gpa, wheel_renderer);
    defer wheel_anim_image.deinit();
    try wheel_anim_image.addClip("idle", .init(0, 0, 0, 0, 1, true));
    try wheel_anim_image.addClip("moving_slow", .init(0, 1, 0, 2, 2, true));
    try wheel_anim_image.addClip("moving_fast", .init(0, 1, 0, 2, 8, true));
    try wheel_anim_image.startNewAnimation("idle");

    var vehicle: Vehicle = .init(
        move_speed,
        vehicle_position,
        &player_state.fuel,
        fuel_reduce_speed,
        max_speed_fuel_threshold,
        .init(vehicle_texture_id, false, .white, null),
        wheel_anim_image,
        &player_char,
        wheel_separation,
        wheel_lifting_y,
        wheel_center_offset_x,
    );
    // End initialize vehicle object =======================

    // Initialize game world drawing =======================
    const render_texture = try rl.loadRenderTexture(
        @intFromFloat(render_texture_size.x),
        @intFromFloat(render_texture_size.y),
    );
    defer rl.unloadRenderTexture(render_texture);
    rl.setTextureFilter(render_texture.texture, .point);

    const draw_dest = rl.Rectangle{
        .x = 0,
        .y = screen_height_f - render_texture_size.y * scale,
        .width = render_texture_size.x * scale,
        .height = render_texture_size.y * scale,
    };

    // negative height flips the render texture, since OpenGL's Y is inverted
    const draw_src = rl.Rectangle{
        .x = 0,
        .y = 0,
        .width = render_texture_size.x,
        .height = -render_texture_size.y,
    };

    var draw_jobs: std.ArrayList(render.DrawJob) = .empty;
    defer draw_jobs.deinit(gpa);

    const block_z_order: isize = -1000;
    const background_object_z_order: isize = -1;
    const player_char_z_order: isize = 0;
    const vehicle_z_order: isize = 1;
    const foreground_object_z_order: isize = 2;
    const collectible_z_order: isize = 3;

    try scene.setupBlocks(
        rand,
        block_size,
        &asset_db.texture_db,
        &block_texture_ids,
        &object_texture_ids,
        &object_weight_cumsum,
        .{
            .vehicle_y = vehicle.position.y,
            .background_z_order = background_object_z_order,
            .foreground_z_order = foreground_object_z_order,
            .collectible_z_order = collectible_z_order,
        },
    );

    try scene.preSpawn(rand, &asset_db.texture_db);
    // End initialize game world drawing =======================

    // Initialize UI Drawing ==========================
    var root_font_size: f32 = 24;
    const fuel_bar_size: rl.Vector2 = .init(
        ui.rem2Px(17.0, root_font_size),
        ui.rem2Px(1.2, root_font_size),
    );
    const fuel_bar_fade_config: ui.UiFadeConfig = .{
        .fade_in_start_sec = 0.0,
        .fade_in_end_sec = 0.0,
        .fade_out_start_sec = 2.0,
        .fade_out_end_sec = 5.0,
    };
    var fuel_bar_alpha: f32 = 1.0;
    var fuel_bar_fill_color: rl.Color = .white;

    const script_font_size = ui.rem2Px(1.5, root_font_size);
    const script_font_spacing = ui.rem2Px(0.1, root_font_size);
    const script_font = try rl.loadFontEx("assets/fonts/fuzzy_bubbles/FuzzyBubbles-Regular.ttf", @trunc(script_font_size), null);
    const script_title_font = try rl.loadFontEx("assets/fonts/fuzzy_bubbles/FuzzyBubbles-Bold.ttf", @trunc(script_font_size * 1.25), null);

    const body_font_size = ui.rem2Px(1.5, root_font_size);
    const body_font_spacing = ui.rem2Px(0.1, root_font_size);
    const body_font = try rl.loadFontEx(
        "assets/fonts/tilt_neon/TiltNeon-Regular-VariableFont_XROT,YROT.ttf",
        @trunc(body_font_size),
        null,
    );
    defer rl.unloadFont(script_font);
    defer rl.unloadFont(script_title_font);
    defer rl.unloadFont(body_font);

    const body_font_color: rl.Color = .ray_white;
    const script_font_color: rl.Color = .init(28, 27, 27, 255);
    const accent_font_color: rl.Color = .init(150, 247, 239, 255);
    const danger_font_color: rl.Color = .init(198, 69, 69, 255);
    const info_font_color: rl.Color = .init(159, 187, 242, 255);
    const disabled_font_color: rl.Color = .init(196, 196, 196, 255);
    const paper_color: rl.Color = .init(249, 243, 219, 255);

    var mouse_pos: rl.Vector2 = .init(0, 0);
    var should_dim_fuelbar: bool = false;

    var hover_texts: std.StringHashMap([:0]const u8) = .init(gpa);
    defer hover_texts.deinit();
    try hover_texts.put("currency_label", "Mysterious objects of the old world, found everywhere, used for exchanging.");
    try hover_texts.put("shop", "Some good stuff here for exchange.");
    try hover_texts.put("fuel_bar", "The fuel of your vehicle, replenish it by doing work with your PC!");
    try hover_texts.put("status_bars", "The necessary statuses to keep yourself productive.");
    try hover_texts.put("story_unlocked_label", "You are recording the story of the world.");
    try hover_texts.put("story_unlocked_list", "You have some records to finish, higher productivity equals faster writing!");
    try hover_texts.put("productivity_label", "Higher productivity equals faster writing!");
    try hover_texts.put("next_event_unlocking", "You are working on the next record.");
    try hover_texts.put("player_character", "Hey! that's yourself!");

    var panel_state: ui.PanelState = .{
        .root_font_size = &root_font_size,
        .screen_width = &screen_width,
        .screen_height = &screen_height,
        .mouse_pos = &mouse_pos,
        .was_key_down = &was_key_down,
        .body_font = &body_font,
        .body_font_size = &body_font_size,
        .body_font_spacing = &body_font_spacing,
        .script_font = &script_font,
        .script_title_font = &script_title_font,
        .script_font_size = &script_font_size,
        .script_font_spacing = &script_font_spacing,
        .body_font_color = &body_font_color,
        .script_font_color = &script_font_color,
        .accent_font_color = &accent_font_color,
        .danger_font_color = &danger_font_color,
        .info_font_color = &info_font_color,
        .disabled_font_color = &disabled_font_color,
        .paper_color = &paper_color,
        .time_passed = &time_passed,
        .happiness = &player_state.happiness,
        .nutrition = &player_state.nutrition,
        .hydration = &player_state.hydration,
        .currency = &player_state.currency,
        .fuel = &player_state.fuel,
        .fuel_bar_alpha = &fuel_bar_alpha,
        .fuel_bar_fill_color = &fuel_bar_fill_color,
        .fuel_bar_size = &fuel_bar_size,
        .fuel_bar_fade_config = &fuel_bar_fade_config,
        .inventory_items = &inventory_items,
        .story_events = &story_events,
        .texture_db = &asset_db.texture_db,
        .hover_texts = &hover_texts,
        .should_dim_fuelbar = &should_dim_fuelbar,
    };
    // End initialize UI drawing =======================

    var input_listener: lstn.Listener = try lstn.Listener.init();

    defer input_listener.deinit();

    // save on exit
    defer if (save_store) |*store| {
        store.save(.{ .player_state = player_state, .time_passed = time_passed }) catch |err| {
            std.log.warn("Could not save game on exit: {s}", .{@errorName(err)});
        };
    };

    // global clock to control movement
    // prevents visual jittering due to uneven movement pace in pixel art
    var movement_clock: motion.FixedStep = .{};

    // Main game loop
    while (game_running) {
        if (rl.windowShouldClose()) {
            player_want_close = true;
        }

        // Variable update =================
        const delta_time = rl.getFrameTime();
        time_passed += delta_time;
        player_state.deplete(delta_time);
        if (player_state.unlocked_stories < story_events.items.len) {
            player_state.advanceStory(delta_time);
        }
        player_state.unlocked_stories = story.updateUnlockedEventCount(story_events.items, &player_state);
        const input_activity = input_listener.poll(rl.getTime());
        if (input_activity.triggered) {
            vehicle.addFuel(if (input_activity.held_repeat) fuel_per_held_input else fuel_per_input);
            prev_input_time = time_passed;
        }
        was_key_down = input_activity.is_down;
        mouse_pos = rl.getMousePosition();

        rl.updateMusicStream(music_track);
        movement_clock.addFrame(delta_time);
        while (movement_clock.tick()) {
            if (vehicle.consumeFuel(motion.FixedStep.delta_time)) {
                std.debug.print("[INFO] Fuel ran out!\n", .{});
            }
            try scene.move(
                rand,
                vehicle.currentMoveSpeed() * motion.FixedStep.delta_time,
                &asset_db.texture_db,
                &object_texture_ids,
                &object_weight_cumsum,
                &collectible_items,
                &collectible_weight_cumsum,
                .{
                    .vehicle_y = vehicle.position.y,
                    .background_z_order = background_object_z_order,
                    .foreground_z_order = foreground_object_z_order,
                    .collectible_z_order = collectible_z_order,
                },
            );
            try scene.updateCollision(player_char.collider, &player_state, player.handlePickup);
        }
        // End variable update ======================

        // Per-frame preparation for drawing ======================
        time_since_save += delta_time;
        if (time_since_save >= save.autosave_interval) {
            if (save_store) |*store| {
                store.save(.{ .player_state = player_state, .time_passed = time_passed }) catch |err| {
                    std.log.warn("Could not autosave game: {s}", .{@errorName(err)});
                };
            }
            time_since_save = 0;
        }

        // Animation update
        try player_char.updateAnimation(delta_time);

        if (!std.mem.eql(u8, vehicle.wheel_anim_image.curr_clip, "moving_fast") and player_state.fuel >= max_speed_fuel_threshold) {
            try vehicle.wheel_anim_image.startNewAnimation("moving_fast");
        } else if (!std.mem.eql(u8, vehicle.wheel_anim_image.curr_clip, "moving_slow") and player_state.fuel < max_speed_fuel_threshold and player_state.fuel > 0) {
            try vehicle.wheel_anim_image.startNewAnimation("moving_slow");
        } else if (!std.mem.eql(u8, vehicle.wheel_anim_image.curr_clip, "idle") and player_state.fuel <= 0) {
            try vehicle.wheel_anim_image.startNewAnimation("idle");
        }
        try vehicle.updateAnimation(delta_time);
        var world_tint: rl.Color = .white;
        should_dim_fuelbar = false;
        if (!rl.isWindowFocused()) {
            const back_pos: rl.Vector2 = lstn.getMousePosBackground(&input_listener);
            if (back_pos.y > screen_height_f - 69 * scale) {
                world_tint.a = 69;
                should_dim_fuelbar = true;
            }
        }

        fuel_bar_alpha = if (rl.isWindowFocused()) 1.0 else @max(0, ui.computeUiAlpha(fuel_bar_fade_config, time_passed - prev_input_time));
        fuel_bar_fill_color = pstat.computeFuelBarColor(&panel_state, vehicle.fuel.*);

        // Collect draw jobs and
        draw_jobs.clearRetainingCapacity();
        // all the blocks, all the items, and the vehicle(3) + character(1)
        try draw_jobs.ensureTotalCapacity(gpa, scene.scene_blocks.len + scene.spawned_entities.items.len + 4);
        try scene.collectDrawJobsAssumeCapacity(
            &draw_jobs,
            &asset_db.texture_db,
            block_z_order,
            movement_clock.stepProgress(),
        );
        const vehicle_draw_jobs: [3]render.DrawJob = try vehicle.drawJobs(&asset_db.texture_db, vehicle_z_order);
        const player_char_draw_job = try player_char.frameDrawJob(&asset_db.texture_db, player_char_z_order);
        draw_jobs.appendAssumeCapacity(vehicle_draw_jobs[0]);
        draw_jobs.appendAssumeCapacity(vehicle_draw_jobs[1]);
        draw_jobs.appendAssumeCapacity(vehicle_draw_jobs[2]);
        draw_jobs.appendAssumeCapacity(player_char_draw_job);
        render.sortDrawJobs(&draw_jobs);
        // End per-frame preparation for drawing ======================

        // Render to Render Texture ================
        rl.beginTextureMode(render_texture);
        rl.clearBackground(.blank);
        for (draw_jobs.items) |job| {
            render.draw(&job);
        }

        rl.endTextureMode();
        // End render to Render Texture =======================

        // Actual draw ===============
        rl.beginDrawing();
        defer rl.endDrawing();
        rl.clearBackground(.blank);

        // draw the render texture on screen
        ui.setGuiGlobalTheme(&panel_state);
        rl.drawTexturePro(
            render_texture.texture,
            draw_src,
            draw_dest,
            .{ .x = 0, .y = 0 },
            0,
            world_tint,
        );

        // when window is focused, show the interactable game panel
        if (rl.isWindowFocused()) {
            rl.clearWindowState(.{
                .window_mouse_passthrough = true,
            });
        } else {
            rl.setWindowState(.{
                .window_mouse_passthrough = true,
            });
        }
        panel_state.hover_text = null;
        const character_frame = player_char_draw_job.rect.?;
        panel_state.hoverRegion("player_character", .init(
            draw_dest.x + (player_char.position.x - character_frame.width / 2) * scale,
            draw_dest.y + (player_char.position.y - character_frame.height) * scale,
            character_frame.width * scale,
            character_frame.height * scale,
        ));
        try panel.drawGamePanel(&panel_state, &player_state);
        try pstat.drawPlayerBars(&panel_state, &player_state, .init(
            player_char.position.x * scale,
            (player_char.position.y - player_char_draw_job.rect.?.height) * scale,
        ));
        story_panel.drawStoryPanel(&panel_state, &player_state);
        try ui.drawHoverText(&panel_state);
        if (player_want_close) {
            confirm_box.drawConfirmPanel(&panel_state, "Save & Exit?", closeApp, closeExitConfirmation);
        }
        // End actual draw ==================
    }
}

test {
    _ = @import("save.zig");
}
