const std = @import("std");
const anim = @import("root").animation;
const render = @import("root").renderer;
const rl = @import("raylib");
const asset = @import("root").asset;
const item = @import("root").item;
const story = @import("root").story;

pub const Character = struct {
    const Self = @This();
    anim_image: anim.AnimatedImage,
    position: rl.Vector2,
    collider: rl.Rectangle,

    pub fn init(anim_image: anim.AnimatedImage, position: rl.Vector2, collider: rl.Rectangle) Self {
        return .{
            .anim_image = anim_image,
            .position = position,
            .collider = collider,
        };
    }
    pub fn updateAnimation(self: *Self, delta_time: f32) !void {
        try self.anim_image.update(delta_time);
    }

    pub fn frameDrawJob(self: *Self, texture_db: *const asset.TextureDatabase, z_order: isize) !render.DrawJob {
        return try self.anim_image.frameDrawJob(texture_db, self.position, z_order);
    }
};

pub const PlayerState = struct {
    const Self = @This();
    happiness: f32,
    nutrition: f32,
    hydration: f32,
    fuel: f32,
    currency: usize,
    story_progress: f32,
    unlocked_stories: usize,

    pub fn init(
        happiness: f32,
        nutrition: f32,
        hydration: f32,
        fuel: f32,
        currency: usize,
        story_progress: f32,
        unlocked_stories: usize,
    ) Self {
        return .{
            .happiness = happiness,
            .nutrition = nutrition,
            .hydration = hydration,
            .fuel = fuel,
            .currency = currency,
            .story_progress = story_progress,
            .unlocked_stories = unlocked_stories,
        };
    }

    pub fn deplete(self: *Self, delta_time: f32) void {
        const happiness_depletion_per_sec: f32 = 1.0 / (120.0 * 60.0);
        const nutrition_depletion_per_sec: f32 = 1.0 / (90.0 * 60.0);
        const hydration_depletion_per_sec: f32 = 1.0 / (60.0 * 60.0);

        self.happiness = std.math.clamp(self.happiness - happiness_depletion_per_sec * delta_time, 0.0, 1.0);
        self.nutrition = std.math.clamp(self.nutrition - nutrition_depletion_per_sec * delta_time, 0.0, 1.0);
        self.hydration = std.math.clamp(self.hydration - hydration_depletion_per_sec * delta_time, 0.0, 1.0);
    }

    pub fn productivity(self: *const Self) f32 {
        return 0.5 * self.happiness + 0.3 * self.nutrition + 0.2 * self.hydration;
    }

    pub fn advanceStory(self: *Self, delta_time: f32) void {
        const story_progress_per_sec: f32 = 1.0;
        self.story_progress += self.productivity() * story_progress_per_sec * delta_time;
    }

    pub fn consumeStoryProgress(self: *Self, story_event: *const story.StoryEvent) bool {
        if (self.story_progress < story_event.progress_required) {
            return false;
        }

        self.story_progress -= story_event.progress_required;
        return true;
    }

    pub fn getCurrentStoryEventProgress(
        self: *const Self,
        story_events: *const std.ArrayList(story.StoryEvent),
    ) ?story.StoryEventProgress {
        if (self.unlocked_stories >= story_events.items.len) {
            return null;
        }

        return .init(
            &story_events.items[self.unlocked_stories],
            self.story_progress,
            self.unlocked_stories,
        );
    }
};

pub fn handlePickup(item_data: *const item.CollectibleItem, player_state: *PlayerState) void {
    item_data.effect.takeEffect(player_state);
    // std.debug.print("Item {} picked up, current happiness: {}\n", .{ item_data.item_id, player_state.happiness });
}

pub fn canAffordShopItem(it: *const item.InventoryItem, player_state: *const PlayerState) bool {
    return player_state.currency >= it.cost;
}

pub fn purchaseShopItem(it: *const item.InventoryItem, player_state: *PlayerState) bool {
    if (!canAffordShopItem(it, player_state)) {
        return false;
    }

    player_state.currency -= it.cost;

    for (it.effects.items) |e| {
        e.takeEffect(player_state);
    }

    return true;
}
