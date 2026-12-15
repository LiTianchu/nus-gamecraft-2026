const std = @import("std");
const rl = @import("raylib");
const asset = @import("root").asset;
const player = @import("root").player;
const res = @import("root").app_types;

pub const CollectibleItemId = usize;
pub const InventoryItemId = usize;

pub const CurrencyIncrease = struct {
    const Self = @This();
    increase_amount: usize,

    pub fn init(increase_amount: usize) Self {
        return .{ .increase_amount = increase_amount };
    }

    pub fn takeEffect(self: *const Self, player_state: *player.PlayerState) void {
        player_state.currency += self.increase_amount;
        player_state.currency = std.math.clamp(player_state.currency, 0, 99999999);
    }
};

pub const HydrationRecover = struct {
    const Self = @This();
    recover_amount: f32,

    pub fn init(recover_amount: f32) Self {
        return .{ .recover_amount = recover_amount };
    }

    pub fn takeEffect(self: *const Self, player_state: *player.PlayerState) void {
        player_state.hydration += self.recover_amount;
        player_state.hydration = std.math.clamp(player_state.hydration, 0.0, 1.0);
    }
};

pub const HydrationDamage = struct {
    const Self = @This();
    damage_amount: f32,
    pub fn init(damage_amount: f32) Self {
        return .{ .damage_amount = damage_amount };
    }
    pub fn takeEffect(self: *const Self, player_state: *player.PlayerState) void {
        player_state.hydration -= self.damage_amount;
        player_state.hydration = std.math.clamp(player_state.hydration, 0.0, 1.0);
    }
};

pub const NutritionRecover = struct {
    const Self = @This();
    recover_amount: f32,

    pub fn init(recover_amount: f32) Self {
        return .{ .recover_amount = recover_amount };
    }

    pub fn takeEffect(self: *const Self, player_state: *player.PlayerState) void {
        player_state.nutrition += self.recover_amount;
        player_state.nutrition = std.math.clamp(player_state.nutrition, 0.0, 1.0);
    }
};

pub const HappinessDamage = struct {
    const Self = @This();
    damage_amount: f32,

    pub fn init(damage_amount: f32) Self {
        return .{ .damage_amount = damage_amount };
    }

    pub fn takeEffect(self: *const Self, player_state: *player.PlayerState) void {
        player_state.happiness -= self.damage_amount;
        player_state.happiness = std.math.clamp(player_state.happiness, 0.0, 1.0);
    }
};

pub const HappinessRecover = struct {
    const Self = @This();
    recover_amount: f32,

    pub fn init(recover_amount: f32) Self {
        return .{ .recover_amount = recover_amount };
    }

    pub fn takeEffect(self: *const Self, player_state: *player.PlayerState) void {
        player_state.happiness += self.recover_amount;
        player_state.happiness = std.math.clamp(player_state.happiness, 0.0, 1.0);
    }
};

pub const FuelRecover = struct {
    const Self = @This();
    recover_amount: f32,

    pub fn init(recover_amount: f32) Self {
        return .{ .recover_amount = recover_amount };
    }
    pub fn takeEffect(self: *const Self, player_state: *player.PlayerState) void {
        player_state.fuel += self.recover_amount;
        player_state.fuel = std.math.clamp(player_state.fuel, 0.0, 1.0);
    }
};

pub const ItemEffect = union(enum) {
    const Self = @This();
    currency_increase: CurrencyIncrease,
    happiness_recover: HappinessRecover,
    happiness_damage: HappinessDamage,
    nutrition_recover: NutritionRecover,
    hydration_recover: HydrationRecover,
    hydration_damage: HydrationDamage,
    fuel_recover: FuelRecover,

    pub fn takeEffect(self: *const Self, player_state: *player.PlayerState) void {
        return switch (self.*) {
            inline else => |s| s.takeEffect(player_state),
        };
    }
};

pub const InventoryItem = struct {
    const Self = @This();
    gpa: std.mem.Allocator,
    item_id: InventoryItemId,
    texture_id: res.TextureId,
    effects: std.ArrayList(ItemEffect),
    cost: usize,
    name: [:0]const u8,
    desc: [:0]const u8,
    effect_desc: [:0]const u8,

    pub fn init(
        gpa: std.mem.Allocator,
        item_id: InventoryItemId,
        texture_id: res.TextureId,
        effects: std.ArrayList(ItemEffect),
        cost: usize,
        name: [:0]const u8,
        desc: [:0]const u8,
        effect_desc: [:0]const u8,
    ) Self {
        return .{
            .gpa = gpa,
            .item_id = item_id,
            .texture_id = texture_id,
            .effects = effects,
            .cost = cost,
            .name = name,
            .desc = desc,
            .effect_desc = effect_desc,
        };
    }

    pub fn deinit(self: *Self) void {
        self.effects.deinit(self.gpa);
        self.gpa.free(self.desc);
        self.gpa.free(self.name);
        self.gpa.free(self.effect_desc);
    }

    pub fn fromJson(gpa: std.mem.Allocator, source: []const u8, texture_db: *const asset.TextureDatabase) !Self {
        const Definition = struct {
            item_id: InventoryItemId,
            texture_path: []const u8,
            effects: []ItemEffect,
            cost: usize,
            name: [:0]const u8,
            desc: [:0]const u8,
            effect_desc: [:0]const u8,
        };

        const parsed = try std.json.parseFromSlice(Definition, gpa, source, .{});
        defer parsed.deinit();
        const definition = parsed.value;

        if (definition.cost < 0) {
            return error.InvalidInventoryItemCost;
        }
        for (definition.effects) |eff| {
            switch (eff) {
                .currency_increase => {},
                inline .hydration_damage, .happiness_damage => |effect| {
                    if (!std.math.isFinite(effect.damage_amount) or effect.damage_amount < 0) {
                        return error.InvalidDamageAmount;
                    }
                },
                inline .happiness_recover,
                .fuel_recover,
                .nutrition_recover,
                .hydration_recover,
                => |effect| {
                    if (!std.math.isFinite(effect.recover_amount) or effect.recover_amount < 0) {
                        return error.InvalidRecoverAmount;
                    }
                },
            }
        }
        const texture_id = texture_db.already_loaded.get(definition.texture_path) orelse return error.ItemTextureNotLoaded;

        var effect_list: std.ArrayList(ItemEffect) = .empty;
        for (definition.effects) |e| {
            try effect_list.append(gpa, e);
        }

        return .init(
            gpa,
            definition.item_id,
            texture_id,
            effect_list,
            definition.cost,
            try gpa.dupeSentinel(u8, definition.name, 0),
            try gpa.dupeSentinel(u8, definition.desc, 0),
            try gpa.dupeSentinel(u8, definition.effect_desc, 0),
        );
    }
};

pub const CollectibleItem = struct {
    const Self = @This();
    item_id: CollectibleItemId,
    texture_id: res.TextureId,
    effect: ItemEffect,
    random_weight: f32,

    pub fn init(item_id: CollectibleItemId, texture_id: res.TextureId, effect: ItemEffect, random_weight: f32) Self {
        return .{
            .item_id = item_id,
            .texture_id = texture_id,
            .effect = effect,
            .random_weight = random_weight,
        };
    }

    pub fn fromJson(gpa: std.mem.Allocator, source: []const u8, texture_db: *const asset.TextureDatabase) !Self {
        const Definition = struct {
            item_id: CollectibleItemId,
            texture_path: []const u8,
            effect: ItemEffect,
            random_weight: f32,
        };
        const parsed = try std.json.parseFromSlice(Definition, gpa, source, .{});
        defer parsed.deinit();
        const definition = parsed.value;
        if (!std.math.isFinite(definition.random_weight) or definition.random_weight < 0) {
            return error.InvalidItemWeight;
        }
        switch (definition.effect) {
            .currency_increase => {},
            inline .hydration_damage, .happiness_damage => |effect| {
                if (!std.math.isFinite(effect.damage_amount) or effect.damage_amount < 0) {
                    return error.InvalidDamageAmount;
                }
            },
            inline .happiness_recover, .fuel_recover, .nutrition_recover, .hydration_recover => |effect| {
                if (!std.math.isFinite(effect.recover_amount) or effect.recover_amount < 0) {
                    return error.InvalidRecoverAmount;
                }
            },
        }
        const texture_id = texture_db.already_loaded.get(definition.texture_path) orelse return error.ItemTextureNotLoaded;
        return .init(definition.item_id, texture_id, definition.effect, definition.random_weight);
    }
};

pub fn loadCollectibleItemsFromFolder(
    gpa: std.mem.Allocator,
    result: *std.ArrayList(CollectibleItem),
    texture_db: *const asset.TextureDatabase,
    folder_path: [:0]const u8,
) !void {
    var paths: std.ArrayList([:0]const u8) = .empty;
    defer asset.freeFileList(gpa, &paths);
    try asset.getFileListFromFolder(gpa, &paths, folder_path, ".json", true);
    if (paths.items.len == 0) {
        return error.NoItemDefinitions;
    }

    const original_len = result.items.len;
    errdefer result.shrinkRetainingCapacity(original_len);
    for (paths.items) |path| {
        const source = rl.loadFileText(path);
        defer rl.unloadFileText(source);
        const item_data = try CollectibleItem.fromJson(gpa, source, texture_db);
        for (result.items) |existing| {
            if (existing.item_id == item_data.item_id) {
                return error.DuplicateCollectibleItemId;
            }
        }
        try result.append(gpa, item_data);
    }
}

pub fn loadInventoryItemsFromFolder(
    gpa: std.mem.Allocator,
    result: *std.ArrayList(InventoryItem),
    texture_db: *const asset.TextureDatabase,
    folder_path: [:0]const u8,
) !void {
    var paths: std.ArrayList([:0]const u8) = .empty;
    defer asset.freeFileList(gpa, &paths);
    try asset.getFileListFromFolder(gpa, &paths, folder_path, ".json", true);
    if (paths.items.len == 0) {
        return error.NoItemDefinitions;
    }

    const original_len = result.items.len;
    errdefer result.shrinkRetainingCapacity(original_len);
    for (paths.items) |path| {
        const source = rl.loadFileText(path);
        defer rl.unloadFileText(source);
        const item_data = try InventoryItem.fromJson(gpa, source, texture_db);
        for (result.items) |existing| {
            if (existing.item_id == item_data.item_id) {
                return error.DuplicateCollectibleItemId;
            }
        }
        try result.append(gpa, item_data);
    }
}
