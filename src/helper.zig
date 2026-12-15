const std = @import("std");
const rl = @import("raylib");
const res = @import("root").app_types;
const asset = @import("root").asset;
const GeneralError = error{
    NotFound,
    OutOfRange,
    EmptyCollection,
    InvalidCollection,
};

pub fn randRangef(rand: std.Random, min: f32, max: f32) f32 {
    return min + rand.float(f32) * (max - min);
}

pub fn easeInOutSine(x: f32) f32 {
    return -(@cos(std.math.pi * x) - 1.0) / 2.0;
}

pub fn easeInOutSmoothstep(x: f32) f32 {
    return x * x * (3.0 - 2.0 * x); // smoothstep
}

pub fn progress(t: f32, start: f32, end: f32) f32 {
    if (end <= start) {
        return if (t >= start) 1.0 else 0.0;
    }
    return std.math.clamp((t - start) / (end - start), 0.0, 1.0);
}

pub fn roundVector2(vec: rl.Vector2) rl.Vector2 {
    return rl.Vector2.init(@round(vec.x), @round(vec.y));
}

pub fn checkRectOverlap(rect1_pos: rl.Vector2, rect1_size: rl.Vector2, rect2_pos: rl.Vector2, rect2_size: rl.Vector2) bool {
    return rl.checkCollisionRecs(
        .init(rect1_pos.x, rect1_pos.y, rect1_size.x, rect1_size.y),
        .init(rect2_pos.x, rect2_pos.y, rect2_size.x, rect2_size.y),
    );
}

pub fn computeCellSize(full_grid_size: rl.Vector2, cell_count_x: usize, cell_count_y: usize) rl.Vector2 {
    const x_f: f32 = @floatFromInt(cell_count_x);
    const y_f: f32 = @floatFromInt(cell_count_y);
    return rl.Vector2.init(
        full_grid_size.x / x_f,
        full_grid_size.y / y_f,
    );
}

pub fn computeMirroredRectH(rect: rl.Rectangle) rl.Rectangle {
    return .init(rect.x, rect.y, -rect.width, rect.height);
}

pub fn sampleWeightedCumsum(
    rand_val: f32,
    weight_cumsum: *const std.ArrayList(f32),
) GeneralError!usize {
    if (weight_cumsum.items.len == 0) {
        return GeneralError.EmptyCollection;
    }

    const total = weight_cumsum.last() orelse 0;

    if (!(total > 0.0)) {
        return GeneralError.InvalidCollection;
    }

    if (rand_val < 0.0 or rand_val > total) {
        return GeneralError.OutOfRange;
    }

    var final_rand_val: f32 = rand_val;
    // fix edge case where the first weight is a zero weight
    if (final_rand_val == 0.0) {
        final_rand_val += 0.000001;
    }

    var start: usize = 0;
    var end: usize = weight_cumsum.items.len - 1;
    while (start < end) {
        const mid: usize = start + @divTrunc(end - start, 2);
        if (weight_cumsum.items[mid] < final_rand_val) {
            start = mid + 1;
        } else {
            end = mid;
        }
    }
    return start;
}

pub fn buildTextureCumsum(
    gpa: std.mem.Allocator,
    result: *std.ArrayList(f32),
    texture_db: *const asset.TextureDatabase,
    texture_ids: *const std.ArrayList(res.TextureId),
    weights: *const std.StringHashMap(f32),
) !void {
    for (texture_ids.items, 0..) |id, i| {
        const texture_res: *asset.TextureResource = texture_db.map.getPtr(id) orelse unreachable;
        const weight = weights.get(texture_res.path) orelse unreachable;
        if (i > 0) {
            try result.append(gpa, result.items[i - 1] + weight);
        } else {
            try result.append(gpa, weight);
        }
    }
}

pub fn vector2FromInts(int1: anytype, int2: anytype) rl.Vector2 {
    return rl.Vector2.init(@floatFromInt(int1), @floatFromInt(int2));
}
