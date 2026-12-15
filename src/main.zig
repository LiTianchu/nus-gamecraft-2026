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
const render = renderer;
const save = @import("save.zig");
const pstat = @import("panel/player_status.zig");
const panel = @import("panel/panel_common.zig");
const story_panel = @import("panel/story_panel.zig");
const confirm_box = @import("panel/confirm_box.zig");
const motion = @import("motion.zig");
const initializer = @import("initializer.zig");

// App close control
var player_want_close: bool = false;
var game_running: bool = true;

// System
const lstn = switch (builtin.os.tag) {
    .windows => @import("platform/windows_listener.zig"),
    .linux => @import("platform/linux_listener.zig"),
    else => @panic("Unsupported OS, only Windows and Linux (X11) are supported."),
};

fn closeExitConfirmation() void {
    player_want_close = false;
}

fn closeApp() void {
    game_running = false;
}

pub fn main(init: std.process.Init) anyerror!void {

    // Initialize global resources ===================
    const gpa = init.gpa;
    var config_arena = std.heap.ArenaAllocator.init(gpa);
    defer config_arena.deinit();
    var config = try initializer.Configuration.load(config_arena.allocator(), "assets/manifest.json");
    const manifest = &config.manifest;
    const theme = &config.theme;
    var prng = std.Random.DefaultPrng.init(manifest.random_seed);
    const rand: std.Random = prng.random();
    var player_state = manifest.initial_player_state;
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
        .window_topmost = manifest.window_topmost,
        .window_mouse_passthrough = false,
    });

    rl.initWindow(800, 450, manifest.window_title);

    rl.setTargetFPS(manifest.target_fps);
    defer rl.closeWindow(); // Close window and OpenGL context
    // End initialize global resources ==========================

    // Compute display size ======================
    const monitor = rl.getCurrentMonitor();
    const monitor_pos = rl.getMonitorPosition(monitor);
    const screen_width = rl.getMonitorWidth(monitor);
    const work_area = initializer.getWorkArea() orelse rl.Rectangle.init(0, 0, 1920, 1080);
    std.debug.print("Work Area Rectangle: ({}, {}, {}, {})\n", .{ work_area.x, work_area.y, work_area.width, work_area.height });
    const screen_height: i32 = @trunc(work_area.height);

    const screen_width_f: f32 = @floatFromInt(screen_width);
    const screen_height_f: f32 = @floatFromInt(screen_height);
    const ref_canvas_width = manifest.ref_canvas_width;
    // Keep pixels square at an integer scale, adapting the canvas to the display.
    const scale = @max(1.0, @floor(screen_width_f / ref_canvas_width));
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
    const music_track = try config.music.play();
    defer rl.unloadMusicStream(music_track);
    // End Loading and enabling music tracks =======================

    var was_key_down = false;
    var prev_input_time: f32 = 0.0;

    var game_data = try initializer.GameData.init(gpa, &config);
    defer game_data.deinit();
    const asset_db = &game_data.asset_db;
    const object_texture_ids = &game_data.object_texture_ids;
    const object_weight_cumsum = &game_data.object_weight_cumsum;
    const collectible_items = &game_data.collectible_items;
    const collectible_weight_cumsum = &game_data.collectible_weight_cumsum;
    const inventory_items = &game_data.inventory_items;
    const story_events = &game_data.story_events;
    player_state.unlocked_stories = story.updateUnlockedEventCount(story_events.items, &player_state);

    var scene = try initializer.initScene(gpa, &config, &game_data, render_texture_size, rand);
    defer scene.deinit();
    var player_char = try initializer.initCharacter(gpa, &config, &game_data, render_texture_size);
    defer player_char.anim_image.deinit();
    var vehicle = try initializer.initVehicle(gpa, &config, &game_data, render_texture_size, &player_state, &player_char);
    defer vehicle.wheel_anim_image.deinit();
    const vehicle_config = &config.vehicle;
    const depth = manifest.scene.object_depth;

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

    // Initialize UI Drawing ==========================
    const fonts = try initializer.loadFonts(theme);
    defer fonts.deinit();
    const fuel_bar_size: rl.Vector2 = .init(
        ui.rem2Px(theme.fuel_bar_size_rem.x, theme.root_font_size),
        ui.rem2Px(theme.fuel_bar_size_rem.y, theme.root_font_size),
    );
    var fuel_bar_alpha = theme.fuel_bar_max_alpha;
    var fuel_bar_fill_color = theme.fuel_bar_fill_color;

    var mouse_pos: rl.Vector2 = .init(0, 0);
    var should_dim_fuelbar: bool = false;

    var panel_state: ui.PanelState = .{
        .theme = theme,
        .root_font_size = &config.theme.root_font_size,
        .screen_width = &screen_width,
        .screen_height = &screen_height,
        .mouse_pos = &mouse_pos,
        .was_key_down = &was_key_down,
        .body_font = &fonts.body_font,
        .body_font_size = &fonts.body_font_size,
        .body_font_spacing = &fonts.body_font_spacing,
        .script_font = &fonts.script_font,
        .script_title_font = &fonts.script_title_font,
        .script_title_font_size = &fonts.script_title_font_size,
        .script_title_font_spacing = &fonts.script_title_font_spacing,
        .script_font_size = &fonts.script_font_size,
        .script_font_spacing = &fonts.script_font_spacing,
        .time_passed = &time_passed,
        .happiness = &player_state.happiness,
        .nutrition = &player_state.nutrition,
        .hydration = &player_state.hydration,
        .currency = &player_state.currency,
        .fuel = &player_state.fuel,
        .fuel_bar_alpha = &fuel_bar_alpha,
        .fuel_bar_fill_color = &fuel_bar_fill_color,
        .fuel_bar_size = &fuel_bar_size,
        .fuel_bar_fade_config = &theme.fuel_bar_fade_config,
        .inventory_items = inventory_items,
        .story_events = story_events,
        .texture_db = &asset_db.texture_db,
        .hover_texts = &config.hover_texts.texts,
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
            vehicle.addFuel(if (input_activity.held_repeat) vehicle_config.fuel_per_held_input else vehicle_config.fuel_per_input);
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
                object_texture_ids,
                object_weight_cumsum,
                collectible_items,
                collectible_weight_cumsum,
                .{
                    .vehicle_y = vehicle.position.y,
                    .background_z_order = depth.background_object_z_order,
                    .foreground_z_order = depth.foreground_object_z_order,
                    .collectible_z_order = depth.collectible_z_order,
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

        if (!std.mem.eql(u8, vehicle.wheel_anim_image.curr_clip, "moving_fast") and player_state.fuel >= vehicle_config.max_speed_fuel_threshold) {
            try vehicle.wheel_anim_image.startNewAnimation("moving_fast");
        } else if (!std.mem.eql(u8, vehicle.wheel_anim_image.curr_clip, "moving_slow") and player_state.fuel < vehicle_config.max_speed_fuel_threshold and player_state.fuel > 0) {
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

        fuel_bar_alpha = theme.fuel_bar_max_alpha * (if (rl.isWindowFocused()) @as(f32, 1.0) else @max(0, ui.computeUiAlpha(theme.fuel_bar_fade_config, time_passed - prev_input_time)));
        fuel_bar_fill_color = pstat.computeFuelBarColor(&panel_state, vehicle.fuel.*);

        // Collect draw jobs and
        draw_jobs.clearRetainingCapacity();
        // all the blocks, all the items, and the vehicle(3) + character(1)
        try draw_jobs.ensureTotalCapacity(gpa, scene.scene_blocks.len + scene.spawned_entities.items.len + 4);
        try scene.collectDrawJobsAssumeCapacity(
            &draw_jobs,
            &asset_db.texture_db,
            depth.block_z_order,
            movement_clock.stepProgress(),
        );
        const vehicle_draw_jobs: [3]render.DrawJob = try vehicle.drawJobs(&asset_db.texture_db, depth.vehicle_z_order);
        const player_char_draw_job = try player_char.frameDrawJob(&asset_db.texture_db, depth.player_char_z_order);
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
    _ = initializer;
}
