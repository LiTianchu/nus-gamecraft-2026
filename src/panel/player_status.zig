const std = @import("std");
const ui = @import("root").ui;
const rl = @import("raylib");
const player = @import("root").player;
const t = @import("root").app_types;
const shop = @import("shop.zig");
const panel = @import("panel_common.zig");

pub fn computeFuelBarColor(state: *const ui.PanelState, fuel: f32) rl.Color {
    var col = ui.computeBarColor(fuel, state.theme.bar_empty_hsv, state.theme.fuel_full_hsv);
    if (state.should_dim_fuelbar.*) {
        col.a = 69;
    }
    return col;
}
pub fn drawProductivityLabel(
    panel_state: *ui.PanelState,
    player_state: *const player.PlayerState,
    rect: rl.Rectangle,
) !void {
    const productivity: f32 = player_state.productivity();
    const side_padding = ui.rem2Px(1.0, panel_state.root_font_size.*);

    rl.drawRectangleRounded(rect, 0.5, 6, panel_state.theme.panel_bg_color);
    panel_state.hoverRegion("productivity_label", rect);
    ui.drawTextPivoted(
        panel_state.body_font.*,
        "Productivity: ",
        t.Direction.left,
        .init(rect.x + side_padding, rect.y + rect.height / 2),
        0,
        panel_state.body_font_size.*,
        panel_state.body_font_spacing.*,
        panel_state.theme.body_font_color,
    );

    var productivity_buf: [64]u8 = undefined;
    const productivity_text = try std.mem.printSentinel(&productivity_buf, "{d:.1}%", .{productivity * 100}, 0);

    ui.drawTextPivoted(
        panel_state.body_font.*,
        productivity_text,
        t.Direction.right,
        .init(rect.x + rect.width - side_padding, rect.y + rect.height / 2),
        0,
        panel_state.body_font_size.*,
        panel_state.body_font_spacing.*,
        panel_state.theme.info_font_color,
    );
}

pub fn drawPlayerBars(
    panel_state: *ui.PanelState,
    player_state: *const player.PlayerState,
    head_position: rl.Vector2,
) !void {
    if (!rl.isWindowFocused()) {
        return;
    }

    const root_font_size = panel_state.root_font_size.*;
    const bar_size: rl.Vector2 = .init(ui.rem2Px(7.0, root_font_size), ui.rem2Px(0.9, root_font_size));
    const bar_spacing = ui.rem2Px(0.5, root_font_size);
    const head_offset = ui.rem2Px(1.5, root_font_size);
    const padding = ui.rem2Px(1.2, root_font_size);
    const label_spacing = ui.rem2Px(1.0, root_font_size);
    const font = panel_state.body_font.*;
    const font_size: f32 = panel_state.body_font_size.*;
    const font_spacing: f32 = panel_state.body_font_spacing.*;
    const row_height = @max(font_size, bar_size.y);
    const preview = if (shop.hoveredShopItem(panel_state)) |selected| shop.previewItemEffects(selected, player_state.*) else player_state.*;
    const bars = [_]struct { name: [:0]const u8, progress: f32, preview: f32, full_hsv: rl.Vector3 }{
        .{ .name = "Happiness:", .progress = player_state.happiness, .preview = preview.happiness, .full_hsv = panel_state.theme.happiness_full_hsv },
        .{ .name = "Nutrition:", .progress = player_state.nutrition, .preview = preview.nutrition, .full_hsv = panel_state.theme.nutrition_full_hsv },
        .{ .name = "Hydration:", .progress = player_state.hydration, .preview = preview.hydration, .full_hsv = panel_state.theme.hydration_full_hsv },
    };
    var label_width: f32 = 0;
    for (bars) |bar| {
        label_width = @max(label_width, rl.measureTextEx(font, bar.name, font_size, font_spacing).x);
    }
    const panel_width = padding * 2 + label_width + label_spacing + bar_size.x;
    const panel_height = padding * 2 + row_height * bars.len + bar_spacing * (bars.len - 1);
    const panel_rect: rl.Rectangle = .init(
        @round(head_position.x - panel_width / 2),
        @round(head_position.y - head_offset - panel_height),
        panel_width,
        panel_height,
    );

    const prod_label_offset_y = ui.rem2Px(4.0, root_font_size);
    const prod_label_height = ui.rem2Px(3.5, root_font_size);
    const prod_label_rect: rl.Rectangle = .init(panel_rect.x, panel_rect.y - prod_label_offset_y, panel_rect.width, prod_label_height);
    try drawProductivityLabel(panel_state, player_state, prod_label_rect);
    rl.drawRectangleRounded(panel_rect, 0.2, 6, panel_state.theme.panel_bg_color);
    panel_state.hoverRegion("status_bars", panel_rect);

    const bubble_tail_width = ui.rem2Px(0.7, root_font_size);
    const bubble_tail_length = ui.rem2Px(1.1, root_font_size);
    const panel_base_y = panel_rect.height + panel_rect.y;
    const panel_mid_x = panel_rect.width / 2 + panel_rect.x;

    // bubble tail
    rl.drawTriangle(
        .init(panel_mid_x - bubble_tail_width / 2, panel_base_y),
        .init(panel_mid_x, panel_base_y + bubble_tail_length),
        .init(panel_mid_x + bubble_tail_width / 2, panel_base_y),
        panel_state.theme.panel_bg_color,
    );

    for (bars, 0..) |bar, i| {
        const row_y = panel_rect.y + padding + @as(f32, @floatFromInt(i)) * (row_height + bar_spacing);
        rl.drawTextEx(font, bar.name, .init(panel_rect.x + padding, row_y), font_size, font_spacing, panel_state.theme.body_font_color);
        panel.drawStyledBarPreview(
            panel_state,
            bar.progress,
            .init(
                panel_rect.x + padding + label_width + label_spacing,
                @round(row_y + (row_height - bar_size.y) / 2),
                bar_size.x,
                bar_size.y,
            ),
            1.0,
            ui.computeBarColor(bar.progress, panel_state.theme.bar_empty_hsv, bar.full_hsv),
            bar.preview,
        );
    }
}
