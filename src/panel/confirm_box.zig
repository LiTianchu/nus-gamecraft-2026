const ui = @import("ui");
const t = @import("app_types");
const rl = @import("raylib");
const rgui = @import("raygui");

pub fn drawConfirmPanel(state: *const ui.PanelState, text: [:0]const u8, comptime on_yes: fn () void, comptime on_no: fn () void) void {
    if (!rl.isWindowFocused()) {
        return;
    }
    const panel_size: rl.Vector2 = .init(500, 300);
    const button_size: rl.Vector2 = .init(150, 50);
    const button_gap_x: f32 = 70;
    const screen_center: rl.Vector2 = state.screenCenter();
    const panel_rect: rl.Rectangle = .init(screen_center.x - panel_size.x / 2, screen_center.y - panel_size.y / 2, panel_size.x, panel_size.y);
    const button_y: f32 = panel_rect.y + panel_rect.height - 100;
    const panel_mid_x: f32 = panel_rect.x + panel_rect.width / 2;

    rl.drawRectangleRounded(panel_rect, 0.2, 6, .black);

    ui.drawTextPivoted(
        state.body_font.*,
        text,
        t.Direction.top,
        .init(panel_mid_x, panel_rect.y + 50),
        0,
        state.body_font_size.*,
        state.body_font_spacing.*,
        state.body_font_color.*,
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
