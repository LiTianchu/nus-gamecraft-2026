const std = @import("std");
const rl = @import("raylib");

// ===== Xlib / XInput2 declarations =====

const Display = opaque {};
const Window = c_ulong;
const Bool = c_int;

const Success = 0;
const GenericEvent = 35;
const Button1Mask = 1 << 8;
const Button2Mask = 1 << 9;
const Button3Mask = 1 << 10;

const XIAllMasterDevices = 1;
const XI_RawKeyPress = 13;
const XI_RawKeyRelease = 14;
const XI_RawButtonPress = 15;
const XI_RawButtonRelease = 16;

const XGenericEventCookie = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    extension: c_int,
    evtype: c_int,
    cookie: c_uint,
    data: ?*anyopaque,
};

// XEvent is a union padded to 24 longs. We only read `type` and `xcookie`.
const XEvent = extern union {
    type: c_int,
    xcookie: XGenericEventCookie,
    pad: [24]c_long,
};

// Truncated after `detail`. This is only ever read through a pointer that
// Xlib gave us, so we never need its full size.
const XIRawEvent = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    extension: c_int,
    evtype: c_int,
    time: c_ulong,
    deviceid: c_int,
    sourceid: c_int,
    detail: c_int,
};

const XIEventMask = extern struct {
    deviceid: c_int,
    mask_len: c_int,
    mask: [*]u8,
};

extern "X11" fn XOpenDisplay(name: ?[*:0]const u8) ?*Display;
extern "X11" fn XCloseDisplay(display: *Display) c_int;
extern "X11" fn XDefaultRootWindow(display: *Display) Window;
extern "X11" fn XFlush(display: *Display) c_int;
extern "X11" fn XPending(display: *Display) c_int;
extern "X11" fn XNextEvent(display: *Display, event: *XEvent) c_int;
extern "X11" fn XGetEventData(display: *Display, cookie: *XGenericEventCookie) Bool;
extern "X11" fn XFreeEventData(display: *Display, cookie: *XGenericEventCookie) void;
extern "X11" fn XQueryExtension(
    display: *Display,
    name: [*:0]const u8,
    major_opcode_return: *c_int,
    first_event_return: *c_int,
    first_error_return: *c_int,
) Bool;
extern "X11" fn XQueryKeymap(display: *Display, keys_return: *[32]u8) c_int;
extern "X11" fn XQueryPointer(
    display: *Display,
    w: Window,
    root_return: *Window,
    child_return: *Window,
    root_x_return: *c_int,
    root_y_return: *c_int,
    win_x_return: *c_int,
    win_y_return: *c_int,
    mask_return: *c_uint,
) Bool;

extern "Xi" fn XIQueryVersion(display: *Display, major_inout: *c_int, minor_inout: *c_int) c_int;
extern "Xi" fn XISelectEvents(display: *Display, win: Window, masks: *XIEventMask, num_masks: c_int) c_int;

// ===== Input tracking =====

const key_count = 256;

// Mouse buttons share the `down` array with keys. X keycodes start at 8,
// so slots 1..7 are free. Same values as the VK_* codes from the Windows version.
const mouse_left = 0x01;
const mouse_right = 0x02;
const mouse_middle = 0x04;
const mouse_x1 = 0x05;
const mouse_x2 = 0x06;

pub const repeat_interval_sec: f64 = 0.15;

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
        if (key == 0 or key >= key_count) {
            return;
        }

        if (is_down and !self.down[key]) {
            self.pressed = true;
        }

        self.down[key] = is_down;
    }

    // X11 button numbers: 1 left, 2 middle, 3 right, 4-7 scroll, 8/9 side buttons
    fn buttonEvent(self: *Pending, button: usize, is_down: bool) void {
        switch (button) {
            1 => self.keyEvent(mouse_left, is_down),
            2 => self.keyEvent(mouse_middle, is_down),
            3 => self.keyEvent(mouse_right, is_down),
            4, 5, 6, 7 => self.scrolled = self.scrolled or is_down,
            8 => self.keyEvent(mouse_x1, is_down),
            9 => self.keyEvent(mouse_x2, is_down),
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

fn setMaskBit(mask: []u8, comptime event: usize) void {
    mask[event >> 3] |= 1 << (event & 7);
}

const Pointer = struct { x: c_int, y: c_int, buttons: c_uint };

pub const Listener = struct {
    display: *Display,
    root: Window,
    xi_opcode: c_int,
    pending: Pending = .{},
    state: State = .{},

    pub const InitError = error{ DisplayOpenFailed, XInputUnavailable, SelectEventsFailed };

    pub fn init() InitError!Listener {
        const display = XOpenDisplay(null) orelse return error.DisplayOpenFailed;
        errdefer _ = XCloseDisplay(display);

        var opcode: c_int = 0;
        var first_event: c_int = 0;
        var first_error: c_int = 0;
        if (XQueryExtension(display, "XInputExtension", &opcode, &first_event, &first_error) == 0) {
            return error.XInputUnavailable;
        }

        // Raw events need XInput 2.0 or newer
        var major: c_int = 2;
        var minor: c_int = 0;
        if (XIQueryVersion(display, &major, &minor) != Success) {
            return error.XInputUnavailable;
        }

        const root = XDefaultRootWindow(display);

        var mask_bits: [4]u8 = @splat(0);
        setMaskBit(&mask_bits, XI_RawKeyPress);
        setMaskBit(&mask_bits, XI_RawKeyRelease);
        setMaskBit(&mask_bits, XI_RawButtonPress);
        setMaskBit(&mask_bits, XI_RawButtonRelease);

        var event_mask: XIEventMask = .{
            .deviceid = XIAllMasterDevices,
            .mask_len = mask_bits.len,
            .mask = &mask_bits,
        };
        if (XISelectEvents(display, root, &event_mask, 1) != Success) {
            return error.SelectEventsFailed;
        }
        _ = XFlush(display);

        return .{ .display = display, .root = root, .xi_opcode = opcode };
    }

    pub fn deinit(self: *Listener) void {
        _ = XCloseDisplay(self.display);
    }

    pub fn poll(self: *Listener, now: f64) Activity {
        self.drainEvents();
        self.releaseMissingKeys();
        return self.state.update(&self.pending, now);
    }

    fn drainEvents(self: *Listener) void {
        while (XPending(self.display) > 0) {
            var event: XEvent = undefined;
            _ = XNextEvent(self.display, &event);

            const cookie = &event.xcookie;
            if (cookie.type != GenericEvent or cookie.extension != self.xi_opcode) continue;
            if (XGetEventData(self.display, cookie) == 0) continue;
            defer XFreeEventData(self.display, cookie);

            const raw: *const XIRawEvent = @ptrCast(@alignCast(cookie.data.?));
            // For raw events, `detail` is the keycode or the button number.
            // Key auto-repeat sends extra presses, which keyEvent ignores.
            switch (cookie.evtype) {
                XI_RawKeyPress => self.pending.keyEvent(@intCast(raw.detail), true),
                XI_RawKeyRelease => self.pending.keyEvent(@intCast(raw.detail), false),
                XI_RawButtonPress => self.pending.buttonEvent(@intCast(raw.detail), true),
                XI_RawButtonRelease => self.pending.buttonEvent(@intCast(raw.detail), false),
                else => {},
            }
        }
    }

    // Equivalent of the GetAsyncKeyState check: drop any key we think is down
    // but the server says is up (e.g. a missed release event).
    fn releaseMissingKeys(self: *Listener) void {
        var down: [key_count]bool = @splat(false);

        // Slots 0..7 are the mouse slots; keep them as tracked unless overridden below.
        @memcpy(down[0..8], self.pending.down[0..8]);

        var keymap: [32]u8 = undefined;
        _ = XQueryKeymap(self.display, &keymap);
        for (8..key_count) |key| {
            down[key] = keymap[key / 8] & (@as(u8, 1) << @intCast(key % 8)) != 0;
        }

        // The core protocol only reports buttons 1-5 in the pointer mask,
        // so the side buttons (8/9) rely on events alone.
        if (self.queryPointer()) |pointer| {
            down[mouse_left] = pointer.buttons & Button1Mask != 0;
            down[mouse_middle] = pointer.buttons & Button2Mask != 0;
            down[mouse_right] = pointer.buttons & Button3Mask != 0;
        }

        self.pending.releaseMissingKeys(&down);
    }

    fn queryPointer(self: *const Listener) ?Pointer {
        var root_return: Window = 0;
        var child_return: Window = 0;
        var root_x: c_int = 0;
        var root_y: c_int = 0;
        var win_x: c_int = 0;
        var win_y: c_int = 0;
        var mask: c_uint = 0;

        // Returns False if the pointer is on a different screen
        if (XQueryPointer(
            self.display,
            self.root,
            &root_return,
            &child_return,
            &root_x,
            &root_y,
            &win_x,
            &win_y,
            &mask,
        ) == 0) return null;

        return .{ .x = root_x, .y = root_y, .buttons = mask };
    }
};

pub fn getMousePosBackground(listener: *const Listener) rl.Vector2 {
    const pointer = listener.queryPointer() orelse return .zero();
    return .init(@floatFromInt(pointer.x), @floatFromInt(pointer.y));
}
