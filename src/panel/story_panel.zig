const std = @import("std");
const ui = @import("root").ui;
const player = @import("root").player;
const rl = @import("raylib");
const story = @import("root").story;
const t = @import("root").app_types;
const asset = @import("root").asset;
pub fn drawStoryPanel(state: *ui.PanelState, player_state: *const player.PlayerState) void {
    if (!rl.isWindowFocused()) {
        return;
    }
    if (rl.isKeyPressed(.x) or rl.isMouseButtonPressed(.right)) {
        state.selected_story = null;
        state.story_scroll = 0;
    }

    const screen_width: f32 = @floatFromInt(state.screen_width.*);
    const screen_height: f32 = @floatFromInt(state.screen_height.*);
    const font_size = state.body_font_size.*;
    const spacing = state.body_font_spacing.*;
    const root_font_size = state.root_font_size.*;
    const min_size = ui.rem2Px(0.1, root_font_size);
    const button_width = @min(ui.rem2Px(24.0, root_font_size), screen_width * 0.23);
    const button_height = font_size * 2;
    const gap = ui.rem2Px(0.4, root_font_size);
    const list_x = screen_width - button_width;
    const header_y = ui.rem2Px(2.6, root_font_size);
    const story_count_label_pos: rl.Vector2 = .init(screen_width - ui.rem2Px(1.0, root_font_size), ui.rem2Px(0.5, root_font_size));

    const list_rect: rl.Rectangle = .init(
        list_x,
        header_y,
        button_width,
        @max(min_size, screen_height - header_y - font_size * 3 - ui.rem2Px(3.5, root_font_size)),
    );

    const content_height = @as(f32, @floatFromInt(player_state.unlocked_stories)) * (button_height + gap);
    const wheel = rl.getMouseWheelMove();

    if (rl.checkCollisionPointRec(state.mouse_pos.*, list_rect)) {
        state.story_list_scroll -= wheel * button_height;
    }

    state.story_list_scroll = std.math.clamp(
        state.story_list_scroll,
        0,
        @max(0, content_height - list_rect.height),
    );

    rl.beginScissorMode(
        @intFromFloat(list_rect.x),
        @intFromFloat(list_rect.y),
        @intFromFloat(list_rect.width),
        @intFromFloat(list_rect.height),
    );
    var row: usize = 0;

    for (0..player_state.unlocked_stories) |index| {
        if (index >= state.story_events.items.len) {
            continue;
        }

        const event = state.story_events.items[index];

        const rect: rl.Rectangle = .init(list_x, list_rect.y + @as(f32, @floatFromInt(row)) * (button_height + gap) - state.story_list_scroll, button_width, button_height);
        row += 1;

        if (rect.y + rect.height <= list_rect.y or rect.y >= list_rect.y + list_rect.height) {
            continue;
        }

        const hovered = rl.checkCollisionPointRec(state.mouse_pos.*, rect) and
            rl.checkCollisionPointRec(state.mouse_pos.*, list_rect);

        if (hovered and rl.isMouseButtonReleased(.left)) {
            state.selected_story = index;
            state.story_scroll = 0;
        }

        const selected = state.selected_story == index;
        rl.drawRectangleRec(rect, if (selected) state.theme.selected_color else if (hovered) state.theme.hover_color else state.theme.panel_bg_color);
        ui.drawRectLinesSides(rect, ui.rem2Px(0.1, root_font_size), state.theme.panel_border_color, false, true, true, false);

        const name_width = rl.measureTextEx(state.body_font.*, event.name, font_size, spacing).x;
        // auto rescale fontsize to fit
        const fit = @min(1, (button_width - ui.rem2Px(1.0, root_font_size)) / @max(min_size, name_width));
        ui.drawTextPivoted(
            state.body_font.*,
            event.name,
            .center,
            .init(rect.x + rect.width / 2, rect.y + rect.height / 2),
            0,
            font_size * fit,
            spacing * fit,
            state.theme.body_font_color,
        );
    }
    if (player_state.getCurrentStoryEventProgress(state.story_events)) |next_story_progress| {
        const next_story_rect: rl.Rectangle = .init(
            list_x,
            list_rect.y + @as(f32, @floatFromInt(row)) * (button_height + gap) - state.story_list_scroll,
            button_width,
            button_height,
        );
        drawNextStoryUnlockProgressBar(state, &next_story_progress, next_story_rect);
        if (rl.checkCollisionPointRec(state.mouse_pos.*, list_rect)) {
            state.hoverRegion("next_event_unlocking", next_story_rect);
        }
    }
    rl.endScissorMode();

    const full_list_rect: rl.Rectangle = .init(
        list_x,
        header_y,
        button_width,
        @min(list_rect.height, @max(0, content_height - state.story_list_scroll - gap)),
    );

    state.hoverRegion("story_unlocked_list", full_list_rect);
    // row = 0 means no story unlocked
    if (row == 0) {
        const text = "No record unlocked yet...";
        const ts = rl.measureTextEx(state.body_font.*, text, font_size, spacing);
        ui.drawTextPivoted(
            state.body_font.*,
            text,
            t.Direction.top_right,
            story_count_label_pos,
            0,
            font_size,
            spacing,
            state.theme.body_font_color,
        );
        state.hoverRegion("story_unlocked_label", .init(story_count_label_pos.x - ts.x, story_count_label_pos.y, ts.x, ts.y));
    } else {
        var status_buffer: [128]u8 = undefined;
        const status = std.mem.printSentinel(
            &status_buffer,
            "Unlocked Records: {}",
            .{player_state.unlocked_stories},
            0,
        ) catch unreachable;

        const ts = rl.measureTextEx(state.body_font.*, status, font_size, spacing);
        ui.drawTextPivoted(
            state.body_font.*,
            status,
            t.Direction.top_right,
            story_count_label_pos,
            0,
            font_size,
            spacing,
            state.theme.body_font_color,
        );

        state.hoverRegion("story_unlocked_label", .init(story_count_label_pos.x - ts.x, story_count_label_pos.y, ts.x, ts.y));
    }

    const selected_index = state.selected_story orelse return;
    const event = &state.story_events.items[selected_index];
    drawEventPagePanel(state, event, wheel);
}

fn drawEventPagePanel(state: *ui.PanelState, event: *const story.StoryEvent, wheel: f32) void {
    const screen_width: f32 = @floatFromInt(state.screen_width.*);
    const screen_height: f32 = @floatFromInt(state.screen_height.*);
    const font_size = state.body_font_size.*;
    const root_font_size = state.root_font_size.*;
    const box: rl.Rectangle = .init(
        screen_width * 0.3,
        ui.rem2Px(3.5, root_font_size),
        screen_width * 0.4,
        screen_height * 0.6,
    );
    const padding = font_size;
    const text_width = box.width - padding * 2;
    const title_size = state.script_title_font_size.*;
    rl.drawRectangleRounded(box, 0.05, 16, state.theme.paper_color);

    const title_height = drawWrappedStoryText(
        state.script_title_font.*,
        state,
        event.name,
        .init(box.x + padding, box.y + padding),
        text_width,
        title_size,
        true,
    );

    const body: rl.Rectangle = .init(
        box.x + padding,
        box.y + padding + title_height + padding / 2,
        text_width,
        @max(ui.rem2Px(0.1, root_font_size), box.height - padding * 3.5 - title_height),
    );
    var text_height: f32 = 0;
    for (event.paragraphs.items) |paragraph| {
        text_height += drawWrappedStoryText(
            state.script_font.*,
            state,
            paragraph,
            .zero(),
            body.width,
            state.script_font_size.*,
            false,
        ) + padding / 2;
    }

    const illustration_res: *asset.TextureResource = state.texture_db.getTextureById(event.texture_id) catch unreachable;
    const illus_width: f32 = @floatFromInt(illustration_res.texture.width);
    const illus_height: f32 = @floatFromInt(illustration_res.texture.height);
    const story_content_height = text_height + padding + illus_height;

    if (rl.checkCollisionPointRec(state.mouse_pos.*, body)) {
        state.story_scroll -= wheel * state.script_font_size.* * 3;
    }

    state.story_scroll = std.math.clamp(state.story_scroll, 0, @max(0, story_content_height - body.height));

    rl.beginScissorMode(@intFromFloat(body.x), @intFromFloat(body.y), @intFromFloat(body.width), @intFromFloat(body.height));
    // draw paragraphs
    var text_y = body.y - state.story_scroll;
    for (event.paragraphs.items) |paragraph| {
        text_y += drawWrappedStoryText(
            state.script_font.*,
            state,
            paragraph,
            .init(body.x, text_y),
            body.width,
            state.script_font_size.*,
            true,
        ) + padding / 2;
    }
    const dash_size: i32 = @ceil(ui.rem2Px(0.3, root_font_size));
    const dash_spacing: i32 = @ceil(ui.rem2Px(0.1, root_font_size));
    rl.drawLineDashed(.init(body.x, text_y), .init(body.x + body.width, text_y), dash_size, dash_spacing, state.theme.script_font_color);
    // draw image

    const illus_src: rl.Rectangle = .init(0, 0, @min(illus_width, text_width), illus_height);
    const illus_dst: rl.Rectangle = .init(body.x, text_y + padding / 2, @min(illus_width, text_width), illus_height);
    rl.drawTexturePro(
        illustration_res.texture,
        illus_src,
        illus_dst,
        .zero(),
        0,
        state.theme.image_tint,
    );
    const illus_bottom_y = text_y + padding / 2 + illus_height;
    rl.drawLineDashed(.init(body.x, illus_bottom_y), .init(body.x + body.width, illus_bottom_y), dash_size, dash_spacing, state.theme.script_font_color);
    rl.endScissorMode();

    ui.drawTextPivoted(
        state.script_font.*,
        if (story_content_height > body.height) "Press X or R-Click to Close | Scroll to read" else "Press X or R-Click to Close",
        t.Direction.bottom_left,
        .init(box.x + padding, box.y + box.height - padding / 2),
        0,
        state.script_font_size.*,
        state.script_font_spacing.*,
        state.theme.script_font_color,
    );
}

fn drawNextStoryUnlockProgressBar(
    panel_state: *const ui.PanelState,
    next_story_progress: *const story.StoryEventProgress,
    rect: rl.Rectangle,
) void {
    rl.drawRectangleRec(rect, panel_state.theme.story_progress_bg_color);
    ui.drawRectLinesSides(rect, ui.rem2Px(0.1, panel_state.root_font_size.*), panel_state.theme.info_font_color, false, true, true, false);

    const progress_thickness = ui.rem2Px(0.5, panel_state.root_font_size.*);

    // std.debug.print("Progress ratio: {}\n", .{next_story_progress.progressRatio()});
    const progress_rect: rl.Rectangle = .init(
        rect.x,
        rect.y + rect.height - progress_thickness,
        rect.width * next_story_progress.progressRatio(),
        progress_thickness,
    );
    const text_left_padding = ui.rem2Px(1.0, panel_state.root_font_size.*);
    ui.drawTextPivoted(
        panel_state.body_font.*,
        "??????",
        t.Direction.left,
        .init(rect.x + text_left_padding, rect.y + rect.height / 2),
        0,
        panel_state.body_font_size.*,
        panel_state.body_font_spacing.*,
        panel_state.theme.disabled_font_color,
    );

    rl.drawRectangleRec(progress_rect, panel_state.theme.accent_font_color);
}

fn drawWrappedStoryText(
    font: rl.Font,
    state: *const ui.PanelState,
    text: []const u8,
    origin: rl.Vector2,
    width: f32,
    font_size: f32,
    draw: bool,
) f32 {
    const line_height = font_size * 1.5;
    var x: f32 = 0;
    var y: f32 = 0;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var first_line = true;
    while (lines.next()) |line| {
        if (!first_line) {
            x = 0;
            y += line_height;
        }
        first_line = false;
        var words = std.mem.tokenizeAny(u8, line, " \t\r");
        while (words.next()) |word| {
            const view = std.unicode.Utf8View.init(word) catch continue;
            var measure = view.iterator();
            var word_width: f32 = 0;
            while (measure.nextCodepointSlice()) |bytes| word_width += storyGlyphWidth(state, font, bytes, font_size);
            const space_width = storyGlyphWidth(state, font, " ", font_size);
            // check if the whole word fits in current line, if not, move it to next line
            if (x > 0) {
                if (x + space_width + word_width > width) {
                    x = 0;
                    y += line_height;
                } else x += space_width;
            }
            var codepoints = view.iterator();
            while (codepoints.nextCodepointSlice()) |bytes| {
                const advance = storyGlyphWidth(state, font, bytes, font_size);
                // check if the current glyph fits current line, if not, move it to next line
                // only matter when the word is longer than the total width of the textbox
                if (x > 0 and x + advance > width) {
                    x = 0;
                    y += line_height;
                }
                if (draw) {
                    rl.drawTextCodepoint(
                        font,
                        std.unicode.utf8Decode(bytes) catch unreachable,
                        .init(origin.x + x, origin.y + y),
                        font_size,
                        state.theme.script_font_color,
                    );
                }
                x += advance;
            }
        }
    }
    return y + line_height;
}

fn storyGlyphWidth(state: *const ui.PanelState, font: rl.Font, bytes: []const u8, font_size: f32) f32 {
    var buffer: [5]u8 = undefined;
    @memcpy(buffer[0..bytes.len], bytes);
    buffer[bytes.len] = 0;
    return rl.measureTextEx(font, buffer[0..bytes.len :0], font_size, 0).x +
        (if (font.texture.id == state.script_title_font.texture.id) state.script_title_font_spacing.* else state.script_font_spacing.*);
}
