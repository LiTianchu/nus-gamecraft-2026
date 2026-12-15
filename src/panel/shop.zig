const std = @import("std");
const rl = @import("raylib");
const rgui = @import("raygui");
const helper = @import("root").helper;
const item = @import("root").item;
const asset = @import("root").asset;
const player = @import("root").player;
const story = @import("root").story;
const ui = @import("root").ui;
const t = @import("root").app_types;

const shop_cells_x: usize = 3;
const shop_cells_y: usize = 5;
const shop_cell_size_rem: f32 = 4.8;
const shop_panel_offset_y_rem: f32 = 2.6;

pub fn previewItemEffects(selected: *const item.InventoryItem, current: player.PlayerState) player.PlayerState {
    var preview = current;
    for (selected.effects.items) |effect| {
        effect.takeEffect(&preview);
    }
    return preview;
}

fn hoveredShopCell(state: *const ui.PanelState) ?usize {
    const mouse_pos = state.mouse_pos.*;
    const shop_cell_size = ui.rem2Px(shop_cell_size_rem, state.root_font_size.*);
    const shop_panel_offset: rl.Vector2 = .init(0, ui.rem2Px(shop_panel_offset_y_rem, state.root_font_size.*));
    const x = mouse_pos.x - shop_panel_offset.x;
    const y = mouse_pos.y - shop_panel_offset.y;
    if (x < 0 or y < 0 or x >= shop_cells_x * shop_cell_size or y >= shop_cells_y * shop_cell_size) {
        return null;
    }

    const column: usize = @intFromFloat(x / shop_cell_size);
    const row: usize = @intFromFloat(y / shop_cell_size);
    return row * shop_cells_x + column;
}

pub fn hoveredShopItem(state: *const ui.PanelState) ?*const item.InventoryItem {
    if (state.selected_story != null) {
        return null;
    }
    const index = hoveredShopCell(state) orelse return null;
    if (index >= state.inventory_items.items.len) {
        return null;
    }
    return &state.inventory_items.items[index];
}

pub fn drawShopInventory(state: *ui.PanelState, player_state: *player.PlayerState) !void {
    var hover_cell: rl.Vector2 = .init(0, 0);
    const cells_x = shop_cells_x;
    const cells_y = shop_cells_y;
    const cell_padding = ui.rem2Px(0.5, state.root_font_size.*);
    const cell_size = ui.rem2Px(shop_cell_size_rem, state.root_font_size.*);
    const shop_panel_offset: rl.Vector2 = .init(0, ui.rem2Px(shop_panel_offset_y_rem, state.root_font_size.*));
    state.hoverRegion("shop", .init(shop_panel_offset.x, shop_panel_offset.y, cells_x * cell_size, cells_y * cell_size));

    const grid_rect: rl.Rectangle = .init(shop_panel_offset.x, shop_panel_offset.y, cell_size * cells_x, cell_size * cells_y);
    rl.drawRectangleRec(grid_rect, state.theme.panel_bg_color);
    _ = rgui.grid(
        grid_rect,
        "",
        cell_size,
        1,
        &hover_cell,
    );

    const info_box_rect: rl.Rectangle = .init(
        cells_x * cell_size + shop_panel_offset.x,
        shop_panel_offset.y,
        ui.rem2Px(33.0, state.root_font_size.*),
        ui.rem2Px(20.0, state.root_font_size.*),
    );

    const selected_cell_index: isize = if (state.selected_story == null) (if (hoveredShopCell(state)) |index| @intCast(index) else -1) else -1;

    if (selected_cell_index >= 0) {
        hover_cell = .init(
            @floatFromInt(@mod(selected_cell_index, cells_x)),
            @floatFromInt(@divTrunc(selected_cell_index, cells_x)),
        );
        var hover_color: rl.Color = state.theme.hover_color;

        if (rl.isMouseButtonReleased(.left)) {
            hover_color = state.theme.selected_color;
            if (isItemHovered(selected_cell_index, state)) {
                const selected: *const item.InventoryItem = try getSelectedItem(selected_cell_index, state);
                if (player.purchaseShopItem(selected, player_state)) {
                    std.debug.print("Purchased: {s}\n", .{selected.name});
                } else {
                    std.debug.print("Purchase {s} failed, not enough currency\n", .{selected.name});
                }
            }
        }

        rl.drawRectangleRec(.init(
            hover_cell.x * cell_size + shop_panel_offset.x,
            hover_cell.y * cell_size + shop_panel_offset.y,
            cell_size,
            cell_size,
        ), hover_color);
    }

    // inventory icons
    for (state.inventory_items.items, 0..) |it, i| {
        const x = i % cells_x;
        const y = @divTrunc(i, cells_x);
        const texture_res: *asset.TextureResource = try state.texture_db.getTextureById(it.texture_id);

        const w_f: f32 = @floatFromInt(texture_res.texture.width);
        const h_f: f32 = @floatFromInt(texture_res.texture.height);
        const src_rect: rl.Rectangle = .init(
            0,
            0,
            w_f,
            h_f,
        );
        const longer_side: f32 = @max(w_f, h_f);
        const draw_area_side_len: f32 = cell_size - cell_padding * 2;
        const ratio: f32 = draw_area_side_len / longer_side;

        const new_size: rl.Vector2 = .init(@round(ratio * w_f), @round(ratio * h_f));
        const cell_top_left: rl.Vector2 = .init(
            @as(f32, @floatFromInt(x)) * cell_size + shop_panel_offset.x,
            @as(f32, @floatFromInt(y)) * cell_size + shop_panel_offset.y,
        );
        const cell_center: rl.Vector2 = .init(cell_top_left.x + cell_size / 2, cell_top_left.y + cell_size / 2);
        const dst_rect: rl.Rectangle = .init(
            cell_center.x,
            cell_center.y,
            new_size.x,
            new_size.y,
        );
        rl.drawTexturePro(texture_res.texture, src_rect, dst_rect, .init(new_size.x / 2, new_size.y / 2), 0, state.theme.image_tint);
    }

    if (isItemHovered(selected_cell_index, state)) {
        const selected_item: *const item.InventoryItem = try getSelectedItem(selected_cell_index, state);
        var item_name_text_buf: [64]u8 = undefined;
        const item_name_text = try std.mem.printSentinel(
            &item_name_text_buf,
            "{s}",
            .{selected_item.name},
            0,
        );

        var item_desc_text_buf: [256]u8 = undefined;
        const item_desc_text = try std.mem.printSentinel(
            &item_desc_text_buf,
            "Information: \n{s}",
            .{selected_item.desc},
            0,
        );

        var item_effect_desc_text_buf: [256]u8 = undefined;
        const item_effect_desc_text = try std.mem.printSentinel(
            &item_effect_desc_text_buf,
            "Effect: \n{s}",
            .{selected_item.effect_desc},
            0,
        );

        var item_cost_text_buf: [64]u8 = undefined;
        const item_cost_text = try std.mem.printSentinel(
            &item_cost_text_buf,
            "Cost: \n{} Empty Bullet Shells",
            .{selected_item.cost},
            0,
        );

        const texts = [_][:0]const u8{ item_name_text, item_desc_text, item_cost_text, item_effect_desc_text };
        const longest_text_width: f32 = ui.computeLongestTextWidth(state.body_font.*, &texts, state.body_font_size.*, state.body_font_spacing.*);
        const info_box_side_padding = ui.rem2Px(1.0, state.root_font_size.*);

        const dynamic_box_width = longest_text_width + info_box_side_padding * 2;
        const dynamic_info_box_rect: rl.Rectangle = .init(info_box_rect.x, info_box_rect.y, dynamic_box_width, info_box_rect.height);
        rl.drawRectangleRec(dynamic_info_box_rect, state.theme.panel_bg_color);
        state.hoverRegion("shop", dynamic_info_box_rect);

        const aligned_x = cell_size * cells_x + shop_panel_offset.x + info_box_side_padding;
        ui.drawTextPivoted(
            state.body_font.*,
            item_name_text,
            t.Direction.top_left,
            .init(
                aligned_x,
                shop_panel_offset.y + cell_padding,
            ),
            0,
            state.body_font_size.*,
            state.body_font_spacing.*,
            state.theme.accent_font_color,
        );

        ui.drawTextPivoted(
            state.body_font.*,
            item_desc_text,
            t.Direction.top_left,
            .init(
                aligned_x,
                shop_panel_offset.y + cell_padding + ui.rem2Px(2.4, state.root_font_size.*),
            ),
            0,
            state.body_font_size.*,
            state.body_font_spacing.*,
            state.theme.body_font_color,
        );

        ui.drawTextPivoted(
            state.body_font.*,
            item_effect_desc_text,
            t.Direction.top_left,
            .init(
                aligned_x,
                shop_panel_offset.y + cell_padding + ui.rem2Px(8.1, state.root_font_size.*),
            ),
            0,
            state.body_font_size.*,
            state.body_font_spacing.*,
            state.theme.info_font_color,
        );

        ui.drawTextPivoted(
            state.body_font.*,
            item_cost_text,
            t.Direction.top_left,
            .init(
                aligned_x,
                shop_panel_offset.y + cell_padding + ui.rem2Px(14.0, state.root_font_size.*),
            ),
            0,
            state.body_font_size.*,
            state.body_font_spacing.*,
            if (player.canAffordShopItem(selected_item, player_state)) state.theme.body_font_color else state.theme.danger_font_color,
        );
        ui.drawRectLinesSides(dynamic_info_box_rect, ui.rem2Px(0.1, state.root_font_size.*), state.theme.panel_border_color, false, true, false, true);
    }
    ui.drawRectLinesSides(grid_rect, ui.rem2Px(0.1, state.root_font_size.*), state.theme.panel_border_color, false, true, false, true);
}

pub fn isItemHovered(selected_cell_index: isize, state: *const ui.PanelState) bool {
    return selected_cell_index >= 0 and
        selected_cell_index < state.inventory_items.items.len;
}

pub fn getSelectedItem(selected_cell_index: isize, state: *const ui.PanelState) !*const item.InventoryItem {
    const index = @as(usize, @intCast(selected_cell_index));

    if (index < 0 or index >= state.inventory_items.items.len) {
        return error.ItemIndexOutOfBound;
    }

    const selected_item: *const item.InventoryItem = &state.inventory_items.items[index];
    return selected_item;
}
