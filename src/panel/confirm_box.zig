const ui = @import("root").ui;
const t = @import("root").app_types;
const rl = @import("raylib");
const rgui = @import("raygui");

pub fn drawConfirmPanel(state: *const ui.PanelState, text: [:0]const u8, comptime on_yes: fn () void, comptime on_no: fn () void) void {
    if (!rl.isWindowFocused()) {
        return;
    }
    const root_font_size = state.root_font_size.*;
    const panel_size: rl.Vector2 = .init(ui.rem2Px(24.0, root_font_size), ui.rem2Px(14.0, root_font_size));
    const button_size: rl.Vector2 = .init(ui.rem2Px(7.0, root_font_size), ui.rem2Px(2.4, root_font_size));
    const button_gap_x = ui.rem2Px(3.5, root_font_size);
    const screen_center: rl.Vector2 = state.screenCenter();
    const panel_rect: rl.Rectangle = .init(screen_center.x - panel_size.x / 2, screen_center.y - panel_size.y / 2, panel_size.x, panel_size.y);
    const button_y: f32 = panel_rect.y + panel_rect.height - ui.rem2Px(4.8, root_font_size);
    const panel_mid_x: f32 = panel_rect.x + panel_rect.width / 2;

    rl.drawRectangleRounded(panel_rect, 0.2, 6, state.theme.panel_bg_color);

    ui.drawTextPivoted(
        state.body_font.*,
        text,
        t.Direction.top,
        .init(panel_mid_x, panel_rect.y + ui.rem2Px(2.4, root_font_size)),
        0,
        state.body_font_size.*,
        state.body_font_spacing.*,
        state.theme.body_font_color,
    );

    const no_btn_rect: rl.Rectangle = .init(
        panel_mid_x - button_gap_x / 2 - button_size.x,
        button_y,
        button_size.x,
        button_size.y,
    );
    const yes_btn_rect: rl.Rectangle = .init(
        panel_mid_x + button_gap_x / 2,
        button_y,
        button_size.x,
        button_size.y,
    );

    const no_clicked: bool = rgui.button(no_btn_rect, "NO");
    const yes_clicked: bool = rgui.button(yes_btn_rect, "YES");

    if (yes_clicked) {
        on_yes();
        return;
    }
    if (no_clicked) {
        on_no();
        return;
    }
}
