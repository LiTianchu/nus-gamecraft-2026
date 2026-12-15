const std = @import("std");
const player = @import("root").player;
const ui = @import("root").ui;
const rl = @import("raylib");
const rgui = @import("raygui");
const shop = @import("shop.zig");
const t = @import("root").app_types;

pub fn drawGamePanel(state: *ui.PanelState, player_state: *player.PlayerState) !void {
    if (rl.isWindowFocused()) {
        try drawTopBarBg(state);
    }
    const fuel_rect: rl.Rectangle = .init(
        @as(f32, @floatFromInt(state.screen_width.*)) / 2 - state.fuel_bar_size.*.x / 2,
        @as(f32, @floatFromInt(state.screen_height.*)) - ui.rem2Px(0.7, state.root_font_size.*) - state.fuel_bar_size.*.y,
        state.fuel_bar_size.*.x,
        state.fuel_bar_size.*.y,
    );
    drawStyledBar(
        state,
        state.fuel.*,
        fuel_rect,
        state.fuel_bar_alpha.*,
        state.fuel_bar_fill_color.*,
    );
    if (rl.isWindowFocused()) {
        state.hoverRegion("fuel_bar", fuel_rect);
        try shop.drawShopInventory(state, player_state);
        try drawStandaloneLabels(state);
    }
}

pub fn drawTopBarBg(state: *const ui.PanelState) !void {
    const height = ui.rem2Px(2.5, state.root_font_size.*);
    const border = ui.rem2Px(0.2, state.root_font_size.*);
    const width: f32 = @floatFromInt(state.screen_width.*);
    rl.drawRectangleRec(.init(0, 0, width, height), state.theme.top_bar_color);
    rl.drawRectangleRec(.init(0, height, width, border), state.theme.top_bar_border_color);
}

pub fn drawStyledBar(state: *const ui.PanelState, progress: f32, rect: rl.Rectangle, alpha: f32, fill_color: rl.Color) void {
    var display_progress = std.math.clamp(progress, 0.0, 1.0);
    const old_fill = rgui.getStyle(.slider, .base_color_pressed);

    var final_alpha = alpha;
    if (state.should_dim_fuelbar.*) {
        final_alpha *= 0.3;
    }

    rgui.setAlpha(final_alpha);
    rgui.setStyle(.slider, .base_color_pressed, rl.colorToInt(fill_color));

    rgui.lock();
    _ = rgui.sliderBar(rect, null, null, &display_progress, 0.0, 1.0);
    rgui.unlock();

    rgui.setStyle(.slider, .base_color_pressed, old_fill);
    rgui.setAlpha(1.0);
}

pub fn drawStyledBarPreview(state: *const ui.PanelState, progress: f32, rect: rl.Rectangle, alpha: f32, fill_color: rl.Color, preview: f32) void {
    drawStyledBar(state, progress, rect, alpha, fill_color);
    const current = std.math.clamp(progress, 0.0, 1.0);
    const target = std.math.clamp(preview, 0.0, 1.0);
    if (current == target) {
        return;
    }

    const border: f32 = @floatFromInt(rgui.getStyle(.slider, .border_width));
    const padding: f32 = @floatFromInt(rgui.getStyle(.slider, .slider_padding));
    const inner_width = @max(0, rect.width - 2 * border);
    rl.drawRectangleRec(.init(
        rect.x + border + @min(current, target) * inner_width,
        rect.y + border + padding,
        @abs(target - current) * inner_width,
        @max(0, rect.height - 2 * (border + padding)),
    ), rl.fade(if (target < current) state.theme.preview_damage_color else state.theme.preview_recover_color, alpha));
}

pub fn drawStandaloneLabels(state: *ui.PanelState) !void {
    const side_padding = ui.rem2Px(1.0, state.root_font_size.*);
    const vertical_padding = ui.rem2Px(0.5, state.root_font_size.*);
    const screen_width: f32 = @floatFromInt(state.screen_width.*);
    const screen_height: f32 = @floatFromInt(state.screen_height.*);
    var currency_text_buf: [64]u8 = undefined;
    const currency: usize = state.currency.*;
    const currency_text = try std.mem.printSentinel(
        &currency_text_buf,
        "Empty Bullet Shells: {}",
        .{currency},
        0,
    );

    var time_text_buf: [64]u8 = undefined;
    const total_seconds: u64 = @intFromFloat(state.time_passed.*);
    const time_text = try std.mem.printSentinel(
        &time_text_buf,
        "{d:0>2}:{d:0>2}:{d:0>2}",
        .{ total_seconds / 3600, (total_seconds / 60) % 60, total_seconds % 60 },
        0,
    );

    ui.drawTextPivoted(
        state.body_font.*,
        currency_text,
        t.Direction.top_left,
        .init(side_padding, vertical_padding),
        0,
        state.body_font_size.*,
        state.body_font_spacing.*,
        state.theme.body_font_color,
    );
    const currency_size = rl.measureTextEx(state.body_font.*, currency_text, state.body_font_size.*, state.body_font_spacing.*);
    state.hoverRegion("currency_label", .init(side_padding, vertical_padding, currency_size.x, currency_size.y));

    if (shop.hoveredShopItem(state)) |selected| {
        var cost_text_buf: [64]u8 = undefined;
        const cost_text = try std.mem.printSentinel(&cost_text_buf, "(-{})", .{selected.cost}, 0);
        const currency_width = rl.measureTextEx(state.body_font.*, currency_text, state.body_font_size.*, state.body_font_spacing.*).x;
        ui.drawTextPivoted(
            state.body_font.*,
            cost_text,
            t.Direction.top_left,
            .init(side_padding + currency_width + ui.rem2Px(0.5, state.root_font_size.*), vertical_padding),
            0,
            state.body_font_size.*,
            state.body_font_spacing.*,
            state.theme.danger_font_color,
        );
    }

    ui.drawTextPivoted(
        state.body_font.*,
        "Time Passed: ",
        t.Direction.bottom_right,
        .init(screen_width - ui.rem2Px(8.1, state.root_font_size.*), screen_height - vertical_padding),
        0,
        state.body_font_size.*,
        state.body_font_spacing.*,
        state.theme.body_font_color,
    );

    ui.drawTextPivoted(
        state.body_font.*,
        time_text,
        t.Direction.bottom_right,
        .init(screen_width - side_padding, screen_height - vertical_padding),
        0,
        state.body_font_size.*,
        state.body_font_spacing.*,
        state.theme.body_font_color,
    );
}
