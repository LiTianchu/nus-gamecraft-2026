const std = @import("std");
const render = @import("root").renderer;
const rl = @import("raylib");
const asset = @import("root").asset;
const helper = @import("root").helper;
const player = @import("root").player;
const anim = @import("root").animation;
pub const Vehicle = struct {
    const Self = @This();
    move_speed: f32,
    position: rl.Vector2,
    fuel: *f32,
    fuel_reduce_speed: f32,
    max_speed_fuel_threshold: f32,
    car_renderer: render.ImageRenderer,
    wheel_anim_image: anim.AnimatedImage,
    player_character: *player.Character,
    wheel_separation: f32,
    wheel_lifting_y: f32,
    wheel_center_offset_x: f32,

    pub fn init(
        move_speed: f32,
        position: rl.Vector2,
        fuel: *f32, // connected to player_state
        fuel_reduce_speed: f32,
        max_speed_fuel_threshold: f32,
        car_renderer: render.ImageRenderer,
        wheel_anim_image: anim.AnimatedImage,
        player_character: *player.Character,
        wheel_sparation: f32,
        wheel_lifting_y: f32,
        wheel_center_offset_x: f32,
    ) Self {
        return .{
            .move_speed = move_speed,
            .position = position,
            .fuel = fuel,
            .fuel_reduce_speed = fuel_reduce_speed,
            .max_speed_fuel_threshold = max_speed_fuel_threshold,
            .car_renderer = car_renderer,
            .wheel_anim_image = wheel_anim_image,
            .player_character = player_character,
            .wheel_separation = wheel_sparation,
            .wheel_lifting_y = wheel_lifting_y,
            .wheel_center_offset_x = wheel_center_offset_x,
        };
    }

    pub fn addFuel(self: *Self, amount: f32) void {
        self.fuel.* += amount;
        self.fuel.* = @max(0.0, @min(1.0, self.fuel.*));
        // std.debug.print("Fuel: {}\n", .{self.fuel});
    }

    pub fn consumeFuel(self: *Self, delta_time: f32) bool {
        const had_fuel = self.fuel.* > 0;
        self.addFuel(-self.fuel_reduce_speed * delta_time);
        return had_fuel and self.fuel.* == 0;
    }

    pub fn currentMoveSpeed(self: *const Self) f32 {
        if (self.fuel.* <= 0) {
            return 0;
        }
        const x = std.math.clamp(self.fuel.* / self.max_speed_fuel_threshold, 0.0, 1.0);
        const cooldown = rl.math.lerp(0.16, 0.0165, helper.easeInOutSine(x));
        return self.move_speed * std.math.clamp(0.0165 / cooldown, 0.0, 1.0);
    }

    pub fn updateAnimation(self: *Self, delta_time: f32) !void {
        try self.wheel_anim_image.update(delta_time);
    }

    pub fn drawJobs(self: *const Self, texture_db: *const asset.TextureDatabase, vehicle_z_order: isize) ![3]render.DrawJob {
        const bottom_y = self.position.y;

        const car_job = try self.car_renderer.drawJob(
            texture_db,
            .init(self.position.x, bottom_y - self.wheel_lifting_y),
            vehicle_z_order,
        );

        const left_wheel_job = try self.wheel_anim_image.frameDrawJob(
            texture_db,
            .init(self.position.x + self.wheel_center_offset_x - self.wheel_separation / 2, bottom_y),
            vehicle_z_order,
        );

        const right_wheel_job = try self.wheel_anim_image.frameDrawJob(
            texture_db,
            .init(self.position.x + self.wheel_center_offset_x + self.wheel_separation / 2, bottom_y),
            vehicle_z_order,
        );

        return .{ car_job, left_wheel_job, right_wheel_job };
    }
};
