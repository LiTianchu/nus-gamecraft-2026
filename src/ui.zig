const std = @import("std");
const rl = @import("raylib");
const rgui = @import("raygui");
const helper = @import("root").helper;
const item = @import("root").item;
const asset = @import("root").asset;
const player = @import("root").player;
const story = @import("root").story;
const t = @import("root").app_types;

pub fn rem2Px(rem: f32, root_font_size: f32) f32 {
    return rem * root_font_size;
}

pub fn px2Rem(size: f32, root_font_size: f32) f32 {
    return size / root_font_size;
}

pub fn computeBarColor(progress: f32, full_hsv: rl.Vector3) rl.Color {
    const hsv_red: rl.Vector3 = .{ .x = 5, .y = 0.5, .z = 0.95 };
    const t_val = std.math.clamp(progress, 0.0, 1.0);
    const lerped_hsv: rl.Vector3 = .{
        .x = rl.math.lerp(hsv_red.x, full_hsv.x, t_val),
        .y = rl.math.lerp(hsv_red.y, full_hsv.y, t_val),
        .z = rl.math.lerp(hsv_red.z, full_hsv.z, t_val),
    };

    const rgb = rl.colorFromHSV(lerped_hsv.x, lerped_hsv.y, lerped_hsv.z);
    return rgb;
}

pub fn computeUiAlpha(
    config: UiFadeConfig,
    sec_passed_since_show: f32,
) f32 {
    const t_val = sec_passed_since_show;
    const fade_in = helper.easeInOutSine(helper.progress(t_val, config.fade_in_start_sec, config.fade_in_end_sec));
    const fade_out = 1.0 - helper.easeInOutSine(helper.progress(t_val, config.fade_out_start_sec, config.fade_out_end_sec));
    return fade_in * fade_out;
}

pub const UiFadeConfig = struct {
    const Self = @This();
    fade_in_start_sec: f32,
    fade_in_end_sec: f32,
    fade_out_start_sec: f32,
    fade_out_end_sec: f32,
    pub fn init(in_start_sec: f32, in_end_sec: f32, out_start_sec: f32, out_end_sec: f32) Self {
        return .{
            .fade_in_start_sec = in_start_sec,
            .fade_in_end_sec = in_end_sec,
            .fade_out_start_sec = out_start_sec,
            .fade_out_end_sec = out_end_sec,
        };
    }
};

pub const PanelState = struct {
    const Self = @This();
    root_font_size: *f32,
    screen_width: *const i32,
    screen_height: *const i32,
    mouse_pos: *rl.Vector2,
    was_key_down: *bool,
    body_font: *const rl.Font,
    body_font_size: *const f32,
    body_font_spacing: *const f32,
    script_font: *const rl.Font,
    script_title_font: *const rl.Font,
    script_font_size: *const f32,
    script_font_spacing: *const f32,
    body_font_color: *const rl.Color,
    script_font_color: *const rl.Color,
    accent_font_color: *const rl.Color,
    danger_font_color: *const rl.Color,
    info_font_color: *const rl.Color,
    disabled_font_color: *const rl.Color,
    paper_color: *const rl.Color,
    time_passed: *f32,
    happiness: *f32,
    nutrition: *f32,
    hydration: *f32,
    currency: *usize,
    fuel: *f32,
    fuel_bar_alpha: *f32,
    fuel_bar_fill_color: *rl.Color,
    fuel_bar_size: *const rl.Vector2,
    fuel_bar_fade_config: *const UiFadeConfig,
    inventory_items: *const std.ArrayList(item.InventoryItem),
    story_events: *const std.ArrayList(story.StoryEvent),
    selected_story: ?usize = null,
    story_scroll: f32 = 0,
    story_list_scroll: f32 = 0,
    texture_db: *const asset.TextureDatabase,
    hover_texts: *const std.StringHashMap([:0]const u8),
    hover_text: ?[:0]const u8 = null,
    should_dim_fuelbar: *bool,

    pub fn hoverRegion(self: *Self, key: []const u8, rect: rl.Rectangle) void {
        if (rl.checkCollisionPointRec(self.mouse_pos.*, rect)) {
            self.hover_text = self.hover_texts.get(key);
        }
    }

    pub fn halfScreenWidth(self: *const Self) i32 {
        return @divTrunc(self.screen_width.*, 2);
    }
    pub fn halfScreenHeight(self: *const Self) i32 {
        return @divTrunc(self.screen_height.*, 2);
    }
    pub fn screenCenter(self: *const Self) rl.Vector2 {
        return .init(@floatFromInt(self.halfScreenWidth()), @floatFromInt(self.halfScreenHeight()));
    }
};

pub fn drawHoverText(state: *const PanelState) !void {
    if (!rl.isWindowFocused()) {
        return;
    }

    const side_padding = rem2Px(1.0, state.root_font_size.*);
    const bottom_padding = rem2Px(0.5, state.root_font_size.*);
    const position: rl.Vector2 = .init(side_padding, @as(f32, @floatFromInt(state.screen_height.*)) - bottom_padding);
    if (state.hover_text) |text| {
        const max_width = @max(rem2Px(0.1, state.root_font_size.*), @as(f32, @floatFromInt(state.halfScreenWidth())) - side_padding * 2);
        var buffer: [1024]u8 = undefined;
        var length: usize = 0;
        var line_start: usize = 0;
        var words = std.mem.tokenizeScalar(u8, text, ' ');
        while (words.next()) |word| {
            const separator = length;
            const candidate = try std.mem.printSentinel(buffer[length..], "{s}{s}", .{ if (length == 0) "" else " ", word }, 0);
            length += candidate.len;
            const line_width = rl.measureTextEx(state.body_font.*, buffer[line_start..length :0], state.body_font_size.*, state.body_font_spacing.*).x;
            if (separator > line_start and line_width > max_width) {
                buffer[separator] = '\n';
                line_start = separator + 1;
            }
        }
        buffer[length] = 0;
        const wrapped_text = buffer[0..length :0];
        drawTextPivoted(
            state.body_font.*,
            wrapped_text,
            t.Direction.bottom_left,
            position,
            0,
            state.body_font_size.*,
            state.body_font_spacing.*,
            state.body_font_color.*,
        );
        return;
    }

    drawTextPivoted(
        state.body_font.*,
        "Unfocus this APP to hide the Panels!",
        t.Direction.bottom_left,
        position,
        0,
        state.body_font_size.*,
        state.body_font_spacing.*,
        state.body_font_color.*,
    );
}

pub fn drawTextPivoted(
    font: rl.Font,
    text: [:0]const u8,
    pivot: t.Direction,
    position: rl.Vector2,
    rotation: f32,
    font_size: f32,
    spacing: f32,
    tint: rl.Color,
) void {
    const text_size: rl.Vector2 = rl.measureTextEx(font, text, font_size, spacing);
    const text_pivot_pos = computePivotPosition(pivot, text_size);
    rl.drawTextPro(
        font,
        text,
        position,
        text_pivot_pos,
        rotation,
        font_size,
        spacing,
        tint,
    );
}

pub fn computePivotPosition(pivot: t.Direction, size: rl.Vector2) rl.Vector2 {
    return switch (pivot) {
        t.Direction.top_left => .init(0, 0),
        t.Direction.top => .init(size.x / 2, 0),
        t.Direction.top_right => .init(size.x, 0),
        t.Direction.left => .init(0, size.y / 2),
        t.Direction.center => .init(size.x / 2, size.y / 2),
        t.Direction.right => .init(size.x, size.y / 2),
        t.Direction.bottom_left => .init(0, size.y),
        t.Direction.bottom => .init(size.x / 2, size.y),
        t.Direction.bottom_right => .init(size.x, size.y),
    };
}

pub fn computeLongestTextWidth(font: rl.Font, texts: []const [:0]const u8, font_size: f32, spacing: f32) f32 {
    var width: f32 = 0;
    for (texts) |txt| {
        const measure: f32 = rl.measureTextEx(font, txt, font_size, spacing).x;
        if (measure > width and measure > 0) {
            width = measure;
        }
    }
    return width;
}

pub fn setGuiGlobalTheme(state: *const PanelState) void {
    rgui.setFont(state.body_font.*);
    rgui.setStyle(.default, .text_size, @trunc(state.body_font_size.*));
    rgui.setStyle(.default, .text_spacing, @trunc(state.body_font_spacing.*));
    rgui.setStyle(.button, .text_color_normal, rl.colorToInt(.black));
    rgui.setStyle(.button, .text_color_pressed, rl.colorToInt(.black));
    rgui.setStyle(.button, .text_color_focused, rl.colorToInt(.black));
    rgui.setStyle(.default, .border_width, @round(rem2Px(0.1, state.root_font_size.*)));
    rgui.setStyle(.slider, .slider_padding, @round(rem2Px(0.1, state.root_font_size.*)));
    rgui.setStyle(.default, .border_color_normal, rl.colorToInt(.ray_white));
    rgui.setStyle(.default, .border_color_disabled, rl.colorToInt(.ray_white));
}

pub fn drawRectLinesSides(rect: rl.Rectangle, thickness: f32, color: rl.Color, top: bool, bottom: bool, left: bool, right: bool) void {
    if (top) {
        // Top
        rl.drawLineEx(.init(rect.x, rect.y), .init(rect.x + rect.width, rect.y), thickness, color);
    }
    if (bottom) {
        // Bottom
        rl.drawLineEx(.init(rect.x, rect.y + rect.height), .init(rect.x + rect.width, rect.y + rect.height), thickness, color);
    }

    if (left) {
        // Left
        rl.drawLineEx(.init(rect.x, rect.y), .init(rect.x, rect.y + rect.height), thickness, color);
    }

    if (right) {
        // Right
        rl.drawLineEx(.init(rect.x + rect.width, rect.y), .init(rect.x + rect.width, rect.y + rect.height), thickness, color);
    }
}
