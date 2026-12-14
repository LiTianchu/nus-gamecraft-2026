const std = @import("std");
const rl = @import("raylib");

const Hook = *opaque {};
const HookProc = *const fn (c_int, usize, isize) callconv(.winapi) isize;
extern "user32" fn GetAsyncKeyState(key: c_int) callconv(.winapi) c_short;
extern "user32" fn SetWindowsHookExW(kind: c_int, callback: HookProc, module: ?*anyopaque, thread_id: u32) callconv(.winapi) ?Hook;
extern "user32" fn CallNextHookEx(hook: ?Hook, code: c_int, message: usize, data: isize) callconv(.winapi) isize;
extern "user32" fn UnhookWindowsHookEx(hook: Hook) callconv(.winapi) c_int;
extern "user32" fn GetCursorPos(pos: *Win32Point) callconv(.winapi) i32;
extern "kernel32" fn GetModuleHandleW(name: ?[*:0]const u16) callconv(.winapi) ?*anyopaque;

const KeyboardHookData = extern struct {
    key: u32,
    scan_code: u32,
    flags: u32,
    time: u32,
    extra_info: usize,
};

const MouseHookData = extern struct {
    x: i32,
    y: i32,
    mouse_data: u32,
    flags: u32,
    time: u32,
    extra_info: usize,
};

const Win32Point = extern struct {
    x: i32,
    y: i32,
};

const WH_KEYBOARD_LL = 13;
const WH_MOUSE_LL = 14;
const WM_KEYDOWN = 0x0100;
const WM_KEYUP = 0x0101;
const WM_SYSKEYDOWN = 0x0104;
const WM_SYSKEYUP = 0x0105;
const WM_LBUTTONDOWN = 0x0201;
const WM_LBUTTONUP = 0x0202;
const WM_RBUTTONDOWN = 0x0204;
const WM_RBUTTONUP = 0x0205;
const WM_MBUTTONDOWN = 0x0207;
const WM_MBUTTONUP = 0x0208;
const WM_MOUSEWHEEL = 0x020A;
const WM_XBUTTONDOWN = 0x020B;
const WM_XBUTTONUP = 0x020C;
const WM_MOUSEHWHEEL = 0x020E;
const key_count = 256;

pub const repeat_interval_sec: f64 = 0.15;

var pending: Pending = .{};

fn keyboardHook(code: c_int, message: usize, data: isize) callconv(.winapi) isize {
    if (code == 0) {
        const event: *const KeyboardHookData = @ptrFromInt(@as(usize, @bitCast(data)));
        pending.keyboardEvent(message, event.key);
    }

    return CallNextHookEx(null, code, message, data);
}

fn mouseHook(code: c_int, message: usize, data: isize) callconv(.winapi) isize {
    if (code == 0) {
        const event: *const MouseHookData = @ptrFromInt(@as(usize, @bitCast(data)));
        pending.mouseEvent(message, event.mouse_data);
    }

    return CallNextHookEx(null, code, message, data);
}

pub const Activity = struct {
    is_down: bool,
    triggered: bool,
    held_repeat: bool = false,
};

const Pending = struct {
    down: [key_count]bool = @splat(false),
    pressed: bool = false,
    scrolled: bool = false,

    fn keyEvent(self: *Pending, key: usize, is_down: bool) void {
        if (key == 0 or key >= 0xFF) {
            return;
        }

        if (is_down and !self.down[key]) {
            self.pressed = true;
        }

        self.down[key] = is_down;
    }

    fn keyboardEvent(self: *Pending, message: usize, key: usize) void {
        switch (message) {
            WM_KEYDOWN, WM_SYSKEYDOWN => self.keyEvent(key, true),
            WM_KEYUP, WM_SYSKEYUP => self.keyEvent(key, false),
            else => {},
        }
    }

    fn mouseEvent(self: *Pending, message: usize, mouse_data: u32) void {
        switch (message) {
            WM_LBUTTONDOWN, WM_LBUTTONUP => self.keyEvent(0x01, message == WM_LBUTTONDOWN),
            WM_RBUTTONDOWN, WM_RBUTTONUP => self.keyEvent(0x02, message == WM_RBUTTONDOWN),
            WM_MBUTTONDOWN, WM_MBUTTONUP => self.keyEvent(0x04, message == WM_MBUTTONDOWN),
            WM_XBUTTONDOWN, WM_XBUTTONUP => {
                const buttons = mouse_data >> 16;
                if (buttons & 1 != 0) {
                    self.keyEvent(0x05, message == WM_XBUTTONDOWN);
                }
                if (buttons & 2 != 0) {
                    self.keyEvent(0x06, message == WM_XBUTTONDOWN);
                }
            },
            WM_MOUSEWHEEL, WM_MOUSEHWHEEL => self.scrolled = true,
            else => {},
        }
    }

    fn releaseMissingKeys(self: *Pending, down: *const [key_count]bool) void {
        for (&self.down, down) |*tracked, current| {
            tracked.* = tracked.* and current;
        }
    }
};

const State = struct {
    next_repeat_at: f64 = 0,
    next_scroll_at: f64 = 0,

    fn update(self: *State, input: *Pending, now: f64) Activity {
        var is_down = false;
        for (input.down) |current| {
            is_down = is_down or current;
        }

        const held = is_down and now >= self.next_repeat_at;
        const pressed = input.pressed;
        if (pressed or held) {
            self.next_repeat_at = now + repeat_interval_sec;
        }

        const scroll = input.scrolled and now >= self.next_scroll_at;
        if (scroll) {
            self.next_scroll_at = now + repeat_interval_sec;
        }
        input.pressed = false;
        input.scrolled = false;

        return .{
            .is_down = is_down,
            .triggered = pressed or held or scroll,
            .held_repeat = held and !pressed and !scroll,
        };
    }
};

pub const Listener = struct {
    mouse_hook: Hook,
    keyboard_hook: Hook,
    state: State = .{},

    pub fn init() error{ MouseHookInstallationFailed, KeyboardHookInstallationFailed }!Listener {
        pending = .{};
        const module = GetModuleHandleW(null);

        const mouse_hook = SetWindowsHookExW(WH_MOUSE_LL, mouseHook, module, 0) orelse
            return error.MouseHookInstallationFailed;
        errdefer _ = UnhookWindowsHookEx(mouse_hook);

        const keyboard_hook = SetWindowsHookExW(WH_KEYBOARD_LL, keyboardHook, module, 0) orelse
            return error.KeyboardHookInstallationFailed;

        return .{ .mouse_hook = mouse_hook, .keyboard_hook = keyboard_hook };
    }

    pub fn deinit(self: *Listener) void {
        _ = UnhookWindowsHookEx(self.keyboard_hook);
        _ = UnhookWindowsHookEx(self.mouse_hook);

        pending = .{};
    }

    pub fn poll(self: *Listener, now: f64) Activity {
        var down: [key_count]bool = @splat(false);

        for (pending.down, 0..) |tracked, key| {
            if (tracked) {
                down[key] = GetAsyncKeyState(@intCast(key)) < 0;
            }
        }

        pending.releaseMissingKeys(&down);

        return self.state.update(&pending, now);
    }
};

pub fn getMousePosBackground(_: *const Listener) rl.Vector2 {
    var pos: Win32Point = .{ .x = 0, .y = 0 };
    const success = GetCursorPos(&pos);

    if (success == 0) {
        return .zero();
    }

    return .init(@floatFromInt(pos.x), @floatFromInt(pos.y));
}
