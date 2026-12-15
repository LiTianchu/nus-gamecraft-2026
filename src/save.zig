const std = @import("std");
const builtin = @import("builtin");
// Zig's test runner replaces the root, so tests use the app's exports directly.
const player = if (builtin.is_test) @import("main.zig").player else @import("root").player;

const data_folder_name: [:0]const u8 = "Tiny Wasteland Chronicler";
pub const autosave_interval: f32 = 30;

pub const Snapshot = struct {
    version: u32 = 1,
    player_state: player.PlayerState,
    time_passed: f32,

    fn validate(self: Snapshot) !void {
        if (self.version != 1) {
            return error.UnsupportedSaveVersion;
        }
        const state = self.player_state;
        for ([_]f32{ state.happiness, state.nutrition, state.hydration, state.fuel }) |value| {
            if (!std.math.isFinite(value) or value < 0 or value > 1) {
                return error.InvalidSave;
            }
        }
        for ([_]f32{ state.story_progress, self.time_passed }) |value| {
            if (!std.math.isFinite(value) or value < 0) {
                return error.InvalidSave;
            }
        }
    }
};

pub const Store = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    dir: std.Io.Dir,

    pub fn init(gpa: std.mem.Allocator, io: std.Io, environ: *const std.process.Environ.Map) !Store {
        const base = try Store.getBaseFolder(gpa, environ);
        const path = try std.fs.path.join(gpa, &.{ base, data_folder_name, "saves" });
        std.debug.print("Save path: {s}\n", .{path});

        defer gpa.free(base);
        defer gpa.free(path);

        return .{ .gpa = gpa, .io = io, .dir = try std.Io.Dir.cwd().createDirPathOpen(io, path, .{}) };
    }

    pub fn deinit(self: *Store) void {
        self.dir.close(self.io);
    }

    fn read(self: *const Store, path: []const u8) !Snapshot {
        const source = try self.dir.readFileAlloc(self.io, path, self.gpa, .limited(64 * 1024));
        defer self.gpa.free(source);

        const parsed = try std.json.parseFromSlice(Snapshot, self.gpa, source, .{ .ignore_unknown_fields = true });
        defer parsed.deinit();

        try parsed.value.validate();

        return parsed.value;
    }

    pub fn load(self: *const Store) !?Snapshot {
        return self.read("autosave.json") catch |primary_error| {
            return self.read("autosave.backup.json") catch |backup_error| {
                if (primary_error == error.FileNotFound and backup_error == error.FileNotFound) {
                    return null;
                }
                return primary_error;
            };
        };
    }

    pub fn save(self: *const Store, snapshot: Snapshot) !void {
        try snapshot.validate();

        const data = try std.json.Stringify.valueAlloc(self.gpa, snapshot, .{ .whitespace = .indent_2 });
        defer self.gpa.free(data);
        {
            const file = try self.dir.createFile(self.io, "autosave.tmp", .{});
            defer file.close(self.io);
            try file.writeStreamingAll(self.io, data);
            try file.sync(self.io);
        }

        if (self.read("autosave.json")) |_| {
            try self.dir.rename("autosave.json", self.dir, "autosave.backup.json", self.io);
        } else |_| {}

        try self.dir.rename("autosave.tmp", self.dir, "autosave.json", self.io);
    }

    fn getBaseFolder(gpa: std.mem.Allocator, environ: anytype) ![]u8 {
        switch (builtin.os.tag) {
            .windows => {
                const base = environ.get("LOCALAPPDATA") orelse ".";
                return gpa.dupe(u8, base);
            },
            .linux => {
                if (environ.get("XDG_DATA_HOME")) |dir| {
                    if (dir.len > 0 and dir[0] == '/') {
                        return gpa.dupe(u8, dir);
                    }
                }
                if (environ.get("HOME")) |home| {
                    return std.fs.path.join(gpa, &.{ home, ".local", "share" });
                }
                return gpa.dupe(u8, ".");
            },
            else => {
                @panic("Unsupported OS, only Windows and Linux (X11) are supported.");
            },
        }
        unreachable;
    }
};

test "autosave restores state and recovers from a corrupt or missing primary" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const store: Store = .{ .gpa = std.testing.allocator, .io = std.testing.io, .dir = tmp.dir };
    try std.testing.expectEqual(@as(?Snapshot, null), try store.load());

    const first: Snapshot = .{ .player_state = .init(0.8, 0.6, 0.4, 0.2, 17, 123, 1), .time_passed = 456 };
    try store.save(first);

    const restored = (try store.load()).?;
    try std.testing.expectEqualDeep(first, restored);

    var second = first;
    second.player_state.currency = 42;

    try store.save(second);
    try std.testing.expectEqual(@as(usize, 42), (try store.load()).?.player_state.currency);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "autosave.json", .data = "broken" });
    try std.testing.expectEqualDeep(first, (try store.load()).?);

    try store.save(second);
    try std.testing.expectEqualDeep(first, try store.read("autosave.backup.json"));
    try tmp.dir.deleteFile(std.testing.io, "autosave.json");
    try std.testing.expectEqualDeep(first, (try store.load()).?);
}

test "save rejects invalid stats and unsupported versions" {
    var snapshot: Snapshot = .{ .player_state = .init(1, 1, 1, 1, 5, 0, 0), .time_passed = 0 };
    snapshot.player_state.happiness = std.math.nan(f32);
    try std.testing.expectError(error.InvalidSave, snapshot.validate());

    snapshot.player_state.happiness = 1;
    snapshot.time_passed = -1;
    try std.testing.expectError(error.InvalidSave, snapshot.validate());

    snapshot.time_passed = 0;
    snapshot.version = 2;
    try std.testing.expectError(error.UnsupportedSaveVersion, snapshot.validate());
}
