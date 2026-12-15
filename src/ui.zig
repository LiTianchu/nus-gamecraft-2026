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

pub fn computeBarColor(progress: f32, empty_hsv: rl.Vector3, full_hsv: rl.Vector3) rl.Color {
    const t_val = std.math.clamp(progress, 0.0, 1.0);
    const lerped_hsv: rl.Vector3 = .{
        .x = rl.math.lerp(empty_hsv.x, full_hsv.x, t_val),
        .y = rl.math.lerp(empty_hsv.y, full_hsv.y, t_val),
        .z = rl.math.lerp(empty_hsv.z, full_hsv.z, t_val),
    };

    const rgb = rl.colorFromHSV(lerped_hsv.x, lerped_hsv.y, lerped_hsv.z);
    return rgb;
}

pub fn computeUiAlpha(
    config: Theme.FadeConfig,
    sec_passed_since_show: f32,
) f32 {
    const t_val = sec_passed_since_show;
    const fade_in = helper.easeInOutSine(helper.progress(t_val, config.fade_in_start_sec, config.fade_in_end_sec));
    const fade_out = 1.0 - helper.easeInOutSine(helper.progress(t_val, config.fade_out_start_sec, config.fade_out_end_sec));
    return fade_in * fade_out;
}

pub const Theme = struct {
    root_font_size: f32,
    body_font_path: [:0]const u8,
    body_font_size_rem: f32,
    body_font_spacing_rem: f32,
    script_font_path: [:0]const u8,
    script_font_spacing_rem: f32,
    script_font_size_rem: f32,
    script_title_font_path: [:0]const u8,
    script_title_font_size_rem: f32,
    script_title_font_spacing_rem: f32,
    body_font_color: rl.Color,
    script_font_color: rl.Color,
    accent_font_color: rl.Color,
    danger_font_color: rl.Color,
    info_font_color: rl.Color,
    disabled_font_color: rl.Color,
    paper_color: rl.Color,
    panel_bg_color: rl.Color,
    top_bar_color: rl.Color,
    panel_border_color: rl.Color,
    top_bar_border_color: rl.Color,
    fuel_bar_size_rem: rl.Vector2,
    fuel_bar_fade_config: FadeConfig,
    fuel_bar_max_alpha: f32,
    fuel_bar_fill_color: rl.Color,
    hover_color: rl.Color,
    selected_color: rl.Color,
    preview_damage_color: rl.Color,
    preview_recover_color: rl.Color,
    story_progress_bg_color: rl.Color,
    image_tint: rl.Color,
    button_text_color: rl.Color,
    bar_empty_hsv: rl.Vector3,
    fuel_full_hsv: rl.Vector3,
    happiness_full_hsv: rl.Vector3,
    nutrition_full_hsv: rl.Vector3,
    hydration_full_hsv: rl.Vector3,

    pub const Definition = struct {
        root_font_size: f32,
        body_font_path: [:0]const u8,
        body_font_size_rem: f32,
        body_font_spacing_rem: f32,
        script_font_path: [:0]const u8,
        script_font_spacing_rem: f32,
        script_font_size_rem: f32,
        script_title_font_path: [:0]const u8,
        script_title_font_size_rem: f32,
        script_title_font_spacing_rem: f32,
        body_font_color: [4]u8,
        script_font_color: [4]u8,
        accent_font_color: [4]u8,
        danger_font_color: [4]u8,
        info_font_color: [4]u8,
        disabled_font_color: [4]u8,
        paper_color: [4]u8,
        panel_bg_color: [4]u8,
        top_bar_color: [4]u8,
        panel_border_color: [4]u8,
        top_bar_border_color: [4]u8,
        fuel_bar_size_rem: [2]f32,
        fuel_bar_fade_config: FadeConfig,
        fuel_bar_max_alpha: f32,
        fuel_bar_fill_color: [4]u8,
        hover_color: [4]u8,
        selected_color: [4]u8,
        preview_damage_color: [4]u8,
        preview_recover_color: [4]u8,
        story_progress_bg_color: [4]u8,
        image_tint: [4]u8,
        button_text_color: [4]u8,
        bar_empty_hsv: [3]f32,
        fuel_full_hsv: [3]f32,
        happiness_full_hsv: [3]f32,
        nutrition_full_hsv: [3]f32,
        hydration_full_hsv: [3]f32,
    };

    pub const FadeConfig = struct {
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

    pub const Fonts = struct {
        body_font: rl.Font,
        script_font: rl.Font,
        script_title_font: rl.Font,
        body_font_size: f32,
        body_font_spacing: f32,
        script_font_size: f32,
        script_font_spacing: f32,
        script_title_font_size: f32,
        script_title_font_spacing: f32,

        pub fn deinit(self: *const Fonts) void {
            rl.unloadFont(self.body_font);
            rl.unloadFont(self.script_font);
            rl.unloadFont(self.script_title_font);
        }
    };

    // Paths are copied into the caller's configuration arena before releasing JSON.
    pub fn fromJson(gpa: std.mem.Allocator, source: []const u8) !Theme {
        const parsed = try std.json.parseFromSlice(Definition, gpa, source, .{});
        defer parsed.deinit();
        const definition = parsed.value;
        if (!std.math.isFinite(definition.root_font_size) or definition.root_font_size <= 0)
            return error.InvalidThemeFontSize;
        var result: Theme = undefined;
        inline for (@typeInfo(Theme).@"struct".field_names, @typeInfo(Theme).@"struct".field_types) |name, Field| {
            const value = @field(definition, name);
            @field(result, name) = if (Field == rl.Color)
                rl.Color.init(value[0], value[1], value[2], value[3])
            else if (Field == rl.Vector2)
                rl.Vector2.init(value[0], value[1])
            else if (Field == rl.Vector3)
                rl.Vector3.init(value[0], value[1], value[2])
            else if (Field == [:0]const u8)
                try gpa.dupeSentinel(u8, value, 0)
            else
                value;
        }
        return result;
    }
};

pub const PanelState = struct {
    const Self = @This();
    theme: *const Theme,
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
    script_title_font_size: *const f32,
    script_title_font_spacing: *const f32,
    script_font_size: *const f32,
    script_font_spacing: *const f32,
    time_passed: *f32,
    happiness: *f32,
    nutrition: *f32,
    hydration: *f32,
    currency: *usize,
    fuel: *f32,
    fuel_bar_alpha: *f32,
    fuel_bar_fill_color: *rl.Color,
    fuel_bar_size: *const rl.Vector2,
    fuel_bar_fade_config: *const Theme.FadeConfig,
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
            state.theme.body_font_color,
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
        state.theme.body_font_color,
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
    rgui.setStyle(.button, .text_color_normal, rl.colorToInt(state.theme.button_text_color));
    rgui.setStyle(.button, .text_color_pressed, rl.colorToInt(state.theme.button_text_color));
    rgui.setStyle(.button, .text_color_focused, rl.colorToInt(state.theme.button_text_color));
    rgui.setStyle(.default, .border_width, @round(rem2Px(0.1, state.root_font_size.*)));
    rgui.setStyle(.slider, .slider_padding, @round(rem2Px(0.1, state.root_font_size.*)));
    rgui.setStyle(.default, .border_color_normal, rl.colorToInt(state.theme.panel_border_color));
    rgui.setStyle(.default, .border_color_disabled, rl.colorToInt(state.theme.panel_border_color));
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
