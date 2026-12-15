const std = @import("std");
const rl = @import("raylib");
const res = @import("root").app_types;

pub const Pivot = enum {
    top_left,
    bottom_center,
};

const AssetError = error{
    AssetNotLoaded,
};

pub const AssetDatabase = struct {
    const Self = @This();
    texture_db: TextureDatabase,
    pub fn init(texture_db: TextureDatabase) Self {
        return .{ .texture_db = texture_db };
    }
    pub fn deinit(self: *Self) void {
        self.texture_db.deinit();
    }
};

pub const TextureDatabase = struct {
    const Self = @This();
    gpa: std.mem.Allocator,
    map: std.AutoHashMap(res.TextureId, TextureResource),
    already_loaded: std.StringHashMap(res.TextureId),
    next_id: usize,

    pub fn init(gpa: std.mem.Allocator) Self {
        return .{ .gpa = gpa, .map = .init(gpa), .already_loaded = .init(gpa), .next_id = 0 };
    }

    pub fn deinit(self: *Self) void {
        var it = self.map.valueIterator();
        while (it.next()) |texture_ptr| {
            texture_ptr.unloadTexture();
        }
        self.map.deinit();
        self.already_loaded.deinit();
    }

    pub fn getOrLoadTexturesByPaths(self: *Self, gpa: std.mem.Allocator, result: *std.ArrayList(res.TextureId), paths: *const std.ArrayList([:0]const u8), pivot: Pivot, tex_filter: rl.TextureFilter) anyerror!void {
        for (paths.items) |p| {
            const texture_id: res.TextureId = try self.getOrLoadTextureByPath(p, pivot, tex_filter);
            try result.append(gpa, texture_id);
        }
    }

    pub fn getOrLoadTextureByPath(self: *Self, path: [:0]const u8, pivot: Pivot, tex_filter: rl.TextureFilter) anyerror!usize {
        if (self.already_loaded.contains(path)) {
            return self.already_loaded.get(path) orelse return error.NotFound;
        }
        const id = self.next_id;
        std.debug.print("[INFO] Loading texture from path: {s}\n", .{path});
        const texture: rl.Texture2D = try rl.loadTexture(path);
        errdefer rl.unloadTexture(texture);
        const texture_res: TextureResource = TextureResource.init(texture, pivot, path);
        try self.map.put(id, texture_res);
        errdefer _ = self.map.remove(id);
        try self.already_loaded.put(path, id);

        rl.setTextureFilter(texture, tex_filter); // no anti-aliasing
        self.next_id += 1;
        return id;
    }

    pub fn getTextureById(self: *const Self, id: res.TextureId) AssetError!*TextureResource {
        return self.map.getPtr(id) orelse AssetError.AssetNotLoaded;
    }
};

pub const TextureResource = struct {
    const Self = @This();
    texture: rl.Texture2D,
    pivot: Pivot,
    path: [:0]const u8,

    pub fn init(texture: rl.Texture2D, pivot: Pivot, path: [:0]const u8) Self {
        return .{
            .texture = texture,
            .pivot = pivot,
            .path = path,
        };
    }

    pub fn unloadTexture(self: *Self) void {
        rl.unloadTexture(self.texture);
    }
};

pub fn getFileListFromFolder(gpa: std.mem.Allocator, result: *std.ArrayList([:0]const u8), folder_path: [:0]const u8, include: [:0]const u8, scan_subdir: bool) anyerror!void {
    const texture_file_list: rl.FilePathList = rl.loadDirectoryFilesEx(folder_path, include, scan_subdir);
    defer rl.unloadDirectoryFiles(texture_file_list);
    var tex_i: usize = 0;
    while (tex_i < texture_file_list.count) : (tex_i += 1) {
        if (texture_file_list.paths[tex_i] == null) {
            continue;
        }
        // replace the windows forward slash
        std.mem.replaceScalar(u8, std.mem.span(texture_file_list.paths[tex_i]), '\\', '/');
    }

    const original_len = result.items.len;
    errdefer {
        for (result.items[original_len..]) |path| {
            gpa.free(path);
        }
        result.shrinkRetainingCapacity(original_len);
    }

    try result.ensureUnusedCapacity(gpa, texture_file_list.count);
    for (0..texture_file_list.count) |i| {
        const path = try gpa.dupeSentinel(u8, std.mem.span(texture_file_list.paths[i]), 0);
        result.appendAssumeCapacity(path);
    }
}

pub fn freeFileList(gpa: std.mem.Allocator, paths: *std.ArrayList([:0]const u8)) void {
    for (paths.items) |path| {
        gpa.free(path);
    }
    paths.deinit(gpa);
}

pub const SpritesheetConfig = struct {
    const Self = @This();
    rows: usize,
    cols: usize,

    pub fn init(rows: usize, cols: usize) Self {
        return .{
            .rows = rows,
            .cols = cols,
        };
    }
};
