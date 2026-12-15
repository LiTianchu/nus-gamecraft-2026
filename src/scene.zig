const std = @import("std");
const rl = @import("raylib");
const res = @import("root").app_types;
const render = @import("root").renderer;
const asset = @import("root").asset;
const helper = @import("root").helper;
const item = @import("root").item;
const player = @import("root").player;
const motion = @import("motion.zig");

const EntityType = enum {
    decoration,
    collectible,
};

const SceneError = error{
    ResourceNotInitialized,
    BlockNotFound,
    TextureNotFound,
};

pub const ObjectDepth = struct {
    vehicle_y: f32,
    background_z_order: isize,
    foreground_z_order: isize,
    collectible_z_order: isize,
};

pub const Scene = struct {
    const Self = @This();
    gpa: std.mem.Allocator,
    horizon_y: f32,
    scene_width: f32,
    scene_height: f32,
    scene_blocks: std.Deque(SceneBlock),
    min_entity_count_per_block: usize,
    max_entity_count_per_block: usize,
    stratified_cells_x: usize,
    stratified_cells_y: usize,
    spawned_entities: std.ArrayList(SpawnedEntity),
    disabled_entities: std.Deque(usize),
    collectible_spawn_distance: f32,
    min_collectible_spawn_distance: f32,
    max_collectible_spawn_distance: f32,
    parallax_layers: std.ArrayList(ParallaxLayer),
    curr_entity_id: usize,
    ground_scroll: motion.PixelScroll = .{},

    pub fn init(
        gpa: std.mem.Allocator,
        horizon_y: f32,
        scene_width: f32,
        scene_height: f32,
        min_entity_count_per_block: usize,
        max_entity_count_per_block: usize,
        collectible_spawn_distance: f32,
        min_collectible_spawn_distance: f32,
        max_collectible_spawn_distance: f32,
        stratified_cells_x: usize,
        stratified_cells_y: usize,
    ) Self {
        return .{
            .gpa = gpa,
            .horizon_y = horizon_y,
            .scene_width = scene_width,
            .scene_height = scene_height,
            .min_entity_count_per_block = min_entity_count_per_block,
            .max_entity_count_per_block = max_entity_count_per_block,
            .stratified_cells_x = stratified_cells_x,
            .stratified_cells_y = stratified_cells_y,
            .scene_blocks = .empty,
            .spawned_entities = .empty,
            .disabled_entities = .empty,
            .collectible_spawn_distance = collectible_spawn_distance,
            .min_collectible_spawn_distance = min_collectible_spawn_distance,
            .max_collectible_spawn_distance = max_collectible_spawn_distance,
            .parallax_layers = .empty,
            .curr_entity_id = 0,
        };
    }

    pub fn deinit(self: *Self) void {
        self.scene_blocks.deinit(self.gpa);
        self.spawned_entities.deinit(self.gpa);
        self.disabled_entities.deinit(self.gpa);
        self.parallax_layers.deinit(self.gpa);
    }

    pub fn setupBlocks(
        self: *Self,
        rand: std.Random,
        block_size: rl.Vector2,
        texture_db: *const asset.TextureDatabase,
        block_texture_ids: *const std.ArrayList(res.TextureId),
        object_texture_ids: *const std.ArrayList(res.TextureId),
        weight_cumsum: *const std.ArrayList(f32),
        object_depth: ObjectDepth,
    ) anyerror!void {
        if (block_texture_ids.items.len == 0) {
            return SceneError.ResourceNotInitialized;
        }

        var x: f32 = 0;
        // 2 blocks of padding
        while (x < self.scene_width + block_size.x * 2) {
            const rand_index = rand.intRangeAtMost(usize, 0, block_texture_ids.items.len - 1);
            const texture_id = block_texture_ids.items[rand_index];

            const new_block = SceneBlock.init(rl.Vector2.init(x, self.horizon_y), rl.Vector2.init(
                block_size.x,
                block_size.y,
            ), render.ImageRenderer.init(texture_id, false, .white, null));

            try self.scene_blocks.pushBack(self.gpa, new_block);

            try self.spawnDecorations(
                rand,
                new_block.position,
                rl.Vector2.init(new_block.size.x, 3),
                texture_db,
                object_texture_ids,
                weight_cumsum,
                object_depth,
            );

            x += new_block.size.x;
        }
    }

    pub fn move(
        self: *Self,
        rand: std.Random,
        move_amount: f32,
        texture_db: *const asset.TextureDatabase,
        object_texture_ids: *const std.ArrayList(res.TextureId),
        object_weight_cumsum: *const std.ArrayList(f32),
        collectible_items: *const std.ArrayList(item.CollectibleItem),
        collectible_weight_cumsum: *const std.ArrayList(f32),
        object_depth: ObjectDepth,
    ) anyerror!void {
        const ground_pixels = self.ground_scroll.advance(move_amount);
        for (0..self.scene_blocks.len) |i| {
            self.scene_blocks.atPtr(i).move(ground_pixels);
        }
        for (self.spawned_entities.items) |*e| {
            if (e.enabled and e.parallax_ratio == 0) {
                e.move(ground_pixels);
            }
        }

        self.collectible_spawn_distance -= move_amount;
        for (self.parallax_layers.items) |*p_layer| {
            try p_layer.move(
                self.gpa,
                rand,
                move_amount,
                &self.spawned_entities,
                &self.disabled_entities,
                texture_db,
                &self.curr_entity_id,
                &self.scene_blocks,
                self.horizon_y,
            );
        }
        // std.debug.print("Remaining dist: {}\n", .{self.collectible_spawn_distance});
        if (self.collectible_spawn_distance <= 0) {
            self.collectible_spawn_distance = helper.randRangef(rand, self.min_collectible_spawn_distance, self.max_collectible_spawn_distance);
            // std.debug.print("Next spawn: {}\n", .{self.collectible_spawn_distance});
            try self.spawnCollectible(
                rand,
                texture_db,
                collectible_items,
                collectible_weight_cumsum,
                object_depth,
            );
        }

        const front: SceneBlock = self.scene_blocks.front() orelse return SceneError.BlockNotFound;
        if (front.position.x + front.size.x < 0) {
            try self.pave(rand, texture_db, object_texture_ids, object_weight_cumsum, object_depth);
        }
        try self.disableOffscreenEntities();
    }

    pub fn collectDrawJobsAssumeCapacity(
        self: *const Self,
        result: *std.ArrayList(render.DrawJob),
        texture_db: *const asset.TextureDatabase,
        block_z_order: isize,
        step_progress: f32,
    ) !void {
        const ground_offset = self.ground_scroll.drawOffsetX(step_progress);
        for (0..self.scene_blocks.len) |i| {
            const blk = self.scene_blocks.atPtr(i);
            var position = blk.position;
            position.x += ground_offset;
            const job = try blk.renderer.drawJob(texture_db, position, block_z_order);
            result.appendAssumeCapacity(job);
        }
        for (self.spawned_entities.items) |e| {
            if (!e.enabled) {
                continue;
            }
            var position = e.position;
            position.x += self.drawOffsetX(e.parallax_ratio, step_progress);
            const job = try e.renderer.drawJob(texture_db, position, e.z_order);
            result.appendAssumeCapacity(job);
        }
    }

    fn drawOffsetX(self: *const Self, parallax_ratio: f32, step_progress: f32) f32 {
        if (parallax_ratio == 0) {
            return self.ground_scroll.drawOffsetX(step_progress);
        }
        for (self.parallax_layers.items) |*layer| {
            if (layer.parallax_ratio == parallax_ratio) {
                return layer.scroll.drawOffsetX(step_progress);
            }
        }
        unreachable;
    }

    fn pave(
        self: *Self,
        rand: std.Random,
        texture_db: *const asset.TextureDatabase,
        object_texture_ids: *const std.ArrayList(res.TextureId),
        weight_cumsum: *const std.ArrayList(f32),
        object_depth: ObjectDepth,
    ) anyerror!void {
        var unloaded_front: SceneBlock = self.scene_blocks.popFront() orelse return SceneError.BlockNotFound;
        const back: SceneBlock = self.scene_blocks.back() orelse return SceneError.BlockNotFound;

        unloaded_front.position.x = back.position.x + back.size.x;
        try self.scene_blocks.pushBack(self.gpa, unloaded_front);
        try self.spawnDecorations(
            rand,
            unloaded_front.position,
            rl.Vector2.init(unloaded_front.size.x, 3),
            texture_db,
            object_texture_ids,
            weight_cumsum,
            object_depth,
        );
    }

    pub fn addParallaxLayer(self: *Self, parallax_layer: ParallaxLayer) !void {
        try self.parallax_layers.append(self.gpa, parallax_layer);
    }

    fn spawnCollectible(
        self: *Self,
        rand: std.Random,
        texture_db: *const asset.TextureDatabase,
        collectible_items: *const std.ArrayList(item.CollectibleItem),
        weight_cumsum: *const std.ArrayList(f32),
        object_depth: ObjectDepth,
    ) !void {
        const rand_val: f32 = helper.randRangef(rand, 0, weight_cumsum.last() orelse 0);
        const rand_index: usize = try helper.sampleWeightedCumsum(rand_val, weight_cumsum);
        const item_data = collectible_items.items[rand_index];
        const texture_id = item_data.texture_id;

        const last_scene_block: SceneBlock = self.scene_blocks.back() orelse unreachable;
        const spawn_position_x: f32 = last_scene_block.position.x + last_scene_block.size.x;
        const spawn_position_y: f32 = self.horizon_y;
        const spawn_position: rl.Vector2 = .init(spawn_position_x, spawn_position_y);

        const texture_res = texture_db.map.get(texture_id) orelse unreachable;
        const texture_size: rl.Vector2 = .init(
            @floatFromInt(texture_res.texture.width),
            @floatFromInt(texture_res.texture.height),
        );

        if (self.disabled_entities.len > 0) {
            const disabled_entity_index: usize = self.disabled_entities.popBack() orelse unreachable;
            var recycled_entity: *SpawnedEntity = &self.spawned_entities.items[disabled_entity_index];
            // reactivate the entity
            recycled_entity.position = spawn_position;
            recycled_entity.z_order = object_depth.collectible_z_order;
            recycled_entity.size = texture_size;
            recycled_entity.renderer = .init(texture_id, false, .white, null);
            recycled_entity.enabled = true;
            recycled_entity.entity_type = EntityType.collectible;
            recycled_entity.item_data = item_data;
            recycled_entity.parallax_ratio = 0;
            // std.debug.print("Recycled disabled entity for collectible: {}\n", .{recycled_entity.entity});
        } else {
            const spawned: SpawnedEntity = .init(
                self.curr_entity_id,
                spawn_position,
                0,
                object_depth.collectible_z_order,
                texture_size,
                .init(texture_id, false, .white, null),
                EntityType.collectible,
                true,
                item_data,
            );

            try self.spawned_entities.append(self.gpa, spawned);
            std.debug.print("Allocated new entity for collectible: {}\n", .{self.curr_entity_id});
            self.curr_entity_id += 1;
        }
    }

    pub fn preSpawn(self: *Self, rand: std.Random, texture_db: *const asset.TextureDatabase) !void {
        for (self.parallax_layers.items, 0..) |*lyr, i| {
            std.debug.print("Pre-spawning parallax layer: {}\n", .{i + 1});
            try lyr.preSpawn(
                self.gpa,
                rand,
                &self.spawned_entities,
                &self.disabled_entities,
                texture_db,
                &self.curr_entity_id,
                &self.scene_blocks,
                self.horizon_y,
            );
        }
    }
    fn spawnDecorations(
        self: *Self,
        rand: std.Random,
        position: rl.Vector2,
        size: rl.Vector2,
        texture_db: *const asset.TextureDatabase,
        object_texture_ids: *const std.ArrayList(res.TextureId),
        weight_cumsum: *const std.ArrayList(f32),
        object_depth: ObjectDepth,
    ) anyerror!void {
        const spawn_count = rand.intRangeAtMost(usize, self.min_entity_count_per_block, self.max_entity_count_per_block);
        const cell_size = helper.computeCellSize(size, self.stratified_cells_x, self.stratified_cells_y);

        for (0..spawn_count) |_| {
            const rand_val: f32 = helper.randRangef(rand, 0, weight_cumsum.last() orelse 0);
            const rand_index: usize = try helper.sampleWeightedCumsum(rand_val, weight_cumsum);
            const texture_id: usize = object_texture_ids.items[rand_index];

            const strat_x: f32 = @floatFromInt(rand.intRangeAtMost(usize, 0, self.stratified_cells_x - 1));
            const strat_y: f32 = @floatFromInt(rand.intRangeAtMost(usize, 0, self.stratified_cells_y - 1));
            const cell_x = helper.randRangef(rand, 0, cell_size.x);
            const cell_y = helper.randRangef(rand, 0, cell_size.y);
            const pos_in_blk = rl.Vector2.init(cell_size.x * strat_x + cell_x, cell_size.y * strat_y + cell_y);
            const pos_in_scene = pos_in_blk.add(position);
            const is_foreground = pos_in_scene.y > object_depth.vehicle_y;
            const tint: rl.Color = if (is_foreground) .white else .init(169, 169, 169, 255);
            const z_order = if (is_foreground)
                object_depth.foreground_z_order
            else
                object_depth.background_z_order;

            const texture_res = texture_db.map.get(texture_id) orelse unreachable;
            const texture_size: rl.Vector2 = .init(
                @floatFromInt(texture_res.texture.width),
                @floatFromInt(texture_res.texture.height),
            );

            const should_flip: bool = helper.randRangef(rand, 0, 1) > 0.5;
            if (self.disabled_entities.len > 0) {
                const disabled_entity_index: usize = self.disabled_entities.popBack() orelse unreachable;
                var recycled_entity: *SpawnedEntity = &self.spawned_entities.items[disabled_entity_index];
                // reactivate the entity
                recycled_entity.position = pos_in_scene;
                recycled_entity.z_order = z_order;
                recycled_entity.size = texture_size;
                recycled_entity.renderer = .init(texture_id, should_flip, tint, null);
                recycled_entity.enabled = true;
                recycled_entity.entity_type = EntityType.decoration;
                recycled_entity.item_data = null;
                recycled_entity.parallax_ratio = 0;
                // std.debug.print("Recycled disabled entity: {}\n", .{recycled_entity.entity});
            } else {
                const spawned: SpawnedEntity = .init(
                    self.curr_entity_id,
                    pos_in_scene,
                    0,
                    z_order,
                    texture_size,
                    .init(texture_id, should_flip, tint, null),
                    EntityType.decoration,
                    true,
                    null,
                );
                try self.spawned_entities.append(self.gpa, spawned);
                // std.debug.print("Allocated new entity: {}\n", .{self.curr_entity_id});
                self.curr_entity_id += 1;
            }
        }
    }

    pub fn updateCollision(
        self: *Self,
        collider: rl.Rectangle,
        player_state: *player.PlayerState,
        comptime on_pickup: fn (item_data: *const item.CollectibleItem, player_state: *player.PlayerState) void,
    ) !void {
        for (self.spawned_entities.items, 0..) |*e, i| {
            if (!e.enabled or e.entity_type != EntityType.collectible) {
                continue;
            }

            const other_collider: rl.Rectangle = .init(e.position.x, e.position.y, e.size.x, e.size.y);
            if (collider.checkCollision(other_collider)) {
                std.debug.assert(e.item_data != null);
                on_pickup(&e.item_data.?, player_state);
                try self.disableEntity(e, i);
            }
        }
    }

    fn disableOffscreenEntities(self: *Self) anyerror!void {
        for (self.spawned_entities.items, 0..) |*e, i| {
            // skip if it is already disabled or it is still visible on screen
            const sample_block: SceneBlock = self.scene_blocks.front() orelse unreachable;

            if (!e.enabled or
                helper.checkRectOverlap(
                    .init(-e.size.x / 2.0, 0),
                    .init(self.scene_width + e.size.x + sample_block.size.x * 2, self.scene_height), // have some padding in x dir
                    e.position,
                    e.size,
                ))
            {
                continue;
            }

            // std.debug.print("Disabled entity {}\n", .{e.entity});
            try self.disableEntity(e, i);
        }
    }

    fn disableEntity(self: *Self, e: *SpawnedEntity, index: usize) !void {
        e.enabled = false;
        try self.disabled_entities.pushFront(self.gpa, index);
        errdefer e.enabled = true;
    }
};

pub const SceneBlock = struct {
    const Self = @This();
    position: rl.Vector2,
    size: rl.Vector2,
    renderer: render.ImageRenderer,

    pub fn init(position: rl.Vector2, size: rl.Vector2, renderer: render.ImageRenderer) Self {
        return .{ .position = position, .size = size, .renderer = renderer };
    }

    pub fn move(self: *Self, move_amount: f32) void {
        self.position.x -= move_amount;
    }
};

pub const SpawnedEntity = struct {
    const Self = @This();
    entity: res.Entity,
    position: rl.Vector2,
    parallax_ratio: f32,
    z_order: isize,
    size: rl.Vector2,
    renderer: render.ImageRenderer,
    entity_type: EntityType,
    enabled: bool,
    item_data: ?item.CollectibleItem,

    pub fn init(
        entity: res.Entity,
        position: rl.Vector2,
        parallax_ratio: f32,
        z_order: isize,
        size: rl.Vector2,
        renderer: render.ImageRenderer,
        entity_type: EntityType,
        enabled: bool,
        item_data: ?item.CollectibleItem,
    ) Self {
        return .{
            .entity = entity,
            .position = position,
            .z_order = z_order,
            .size = size,
            .renderer = renderer,
            .entity_type = entity_type,
            .enabled = enabled,
            .parallax_ratio = parallax_ratio,
            .item_data = item_data,
        };
    }

    pub fn move(self: *Self, move_amount: f32) void {
        self.position.x -= move_amount;
    }
};

pub const ParallaxLayer = struct {
    const Self = @This();
    parallax_ratio: f32,
    spawn_distance: f32,
    min_spawn_distance: f32,
    max_spawn_distance: f32,
    texture_ids: *const std.ArrayList(res.TextureId),
    weight_cumsum: *const std.ArrayList(f32),
    z_order: isize,
    atmosphere_tint: rl.Color,
    scroll: motion.PixelScroll = .{},

    pub fn init(
        parallax_ratio: f32,
        spawn_distance: f32,
        min_spawn_distance: f32,
        max_spawn_distance: f32,
        texture_ids: *const std.ArrayList(res.TextureId),
        weight_cumsum: *const std.ArrayList(f32),
        atmosphere_tint: rl.Color,
        z_order: isize,
    ) Self {
        return .{
            .parallax_ratio = parallax_ratio,
            .spawn_distance = spawn_distance,
            .min_spawn_distance = min_spawn_distance,
            .max_spawn_distance = max_spawn_distance,
            .texture_ids = texture_ids,
            .weight_cumsum = weight_cumsum,
            .atmosphere_tint = atmosphere_tint,
            .z_order = z_order,
        };
    }

    pub fn preSpawn(
        self: *Self,
        gpa: std.mem.Allocator,
        rand: std.Random,
        spawned_entities: *std.ArrayList(SpawnedEntity),
        disabled_entities: *std.Deque(usize),
        texture_db: *const asset.TextureDatabase,
        curr_entity_id: *usize,
        scene_blocks: *const std.Deque(SceneBlock),
        horizon_y: f32,
    ) !void {
        var total_width: f32 = 0;
        for (0..scene_blocks.len) |i| {
            const blk: *SceneBlock = scene_blocks.atPtr(i);
            total_width += blk.size.x;
        }

        var curr_x: f32 = helper.randRangef(rand, self.min_spawn_distance, self.max_spawn_distance);
        while (curr_x < total_width) {
            const spawn_position: rl.Vector2 = .init(curr_x, horizon_y);
            curr_x += helper.randRangef(rand, self.min_spawn_distance, self.max_spawn_distance);
            try self.spawnAt(
                gpa,
                rand,
                spawn_position,
                spawned_entities,
                disabled_entities,
                texture_db,
                curr_entity_id,
            );
        }
    }

    pub fn move(
        self: *Self,
        gpa: std.mem.Allocator,
        rand: std.Random,
        move_amount: f32,
        spawned_entities: *std.ArrayList(SpawnedEntity),
        disabled_entities: *std.Deque(usize),
        texture_db: *const asset.TextureDatabase,
        curr_entity_id: *usize,
        scene_blocks: *const std.Deque(SceneBlock),
        horizon_y: f32,
    ) !void {
        const distance = move_amount * (1 - self.parallax_ratio);
        const pixels = self.scroll.advance(distance);
        for (spawned_entities.items) |*e| {
            if (e.enabled and e.parallax_ratio == self.parallax_ratio) {
                e.move(pixels);
            }
        }
        self.spawn_distance -= distance;
        if (self.spawn_distance <= 0) {
            self.spawn_distance = helper.randRangef(rand, self.min_spawn_distance, self.max_spawn_distance);
            try self.spawn(gpa, rand, spawned_entities, disabled_entities, texture_db, curr_entity_id, scene_blocks, horizon_y);
        }
    }

    fn spawn(
        self: *Self,
        gpa: std.mem.Allocator,
        rand: std.Random,
        spawned_entities: *std.ArrayList(SpawnedEntity),
        disabled_entities: *std.Deque(usize),
        texture_db: *const asset.TextureDatabase,
        curr_entity_id: *usize,
        scene_blocks: *const std.Deque(SceneBlock),
        horizon_y: f32,
    ) !void {
        const last_scene_block: SceneBlock = scene_blocks.back() orelse unreachable;
        const spawn_position_x: f32 = last_scene_block.position.x + last_scene_block.size.x;
        const spawn_position_y: f32 = horizon_y;
        const spawn_position: rl.Vector2 = .init(spawn_position_x, spawn_position_y);
        try self.spawnAt(
            gpa,
            rand,
            spawn_position,
            spawned_entities,
            disabled_entities,
            texture_db,
            curr_entity_id,
        );
    }
    fn spawnAt(
        self: *Self,
        gpa: std.mem.Allocator,
        rand: std.Random,
        spawn_position: rl.Vector2,
        spawned_entities: *std.ArrayList(SpawnedEntity),
        disabled_entities: *std.Deque(usize),
        texture_db: *const asset.TextureDatabase,
        curr_entity_id: *usize,
    ) !void {
        const rand_val: f32 = helper.randRangef(rand, 0, self.weight_cumsum.last() orelse 0);
        const rand_index: usize = try helper.sampleWeightedCumsum(rand_val, self.weight_cumsum);
        const texture_id = self.texture_ids.items[rand_index];
        try self.place(
            gpa,
            rand,
            spawned_entities,
            disabled_entities,
            texture_db,
            curr_entity_id,
            texture_id,
            spawn_position,
        );
    }

    fn place(
        self: *Self,
        gpa: std.mem.Allocator,
        rand: std.Random,
        spawned_entities: *std.ArrayList(SpawnedEntity),
        disabled_entities: *std.Deque(usize),
        texture_db: *const asset.TextureDatabase,
        curr_entity_id: *usize,
        texture_id: res.TextureId,
        spawn_position: rl.Vector2,
    ) !void {
        const texture_res = texture_db.map.get(texture_id) orelse unreachable;
        const texture_size: rl.Vector2 = .init(
            @floatFromInt(texture_res.texture.width),
            @floatFromInt(texture_res.texture.height),
        );

        const should_flip: bool = helper.randRangef(rand, 0, 1) > 0.5;
        if (disabled_entities.len > 0) {
            const disabled_entity_index: usize = disabled_entities.popBack() orelse unreachable;
            var recycled_entity: *SpawnedEntity = &spawned_entities.items[disabled_entity_index];
            // reactivate the entity
            recycled_entity.position = spawn_position;
            recycled_entity.z_order = self.z_order;
            recycled_entity.size = texture_size;
            recycled_entity.renderer = .init(texture_id, should_flip, self.atmosphere_tint, null);
            recycled_entity.enabled = true;
            recycled_entity.entity_type = EntityType.decoration;
            recycled_entity.item_data = null;
            recycled_entity.parallax_ratio = self.parallax_ratio;
            // std.debug.print("Recycled disabled entity for collectible: {}\n", .{recycled_entity.entity});
        } else {
            const spawned: SpawnedEntity = .init(
                curr_entity_id.*,
                spawn_position,
                self.parallax_ratio,
                self.z_order,
                texture_size,
                .init(texture_id, should_flip, self.atmosphere_tint, null),
                EntityType.decoration,
                true,
                null,
            );

            try spawned_entities.append(gpa, spawned);
            std.debug.print("Allocated new entity for collectible: {}\n", .{curr_entity_id});
            curr_entity_id.* += 1;
        }
    }
};
