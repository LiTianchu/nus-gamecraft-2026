// GLFW =============
pub extern fn glfwGetX11Window(window: *anyopaque) c_ulong;
pub extern fn glfwGetX11Display() ?*Display;
// End GLFW =======

// X11
pub const Window = c_ulong;
pub const Display = opaque {};
pub const Atom = c_ulong;
pub const Bool = c_int;
pub const XA_CARDINAL: Atom = 6;

pub extern "X11" fn XGetWindowProperty(
    display: *Display,
    w: Window,
    property: Atom,
    long_offset: c_long,
    long_length: c_long,
    delete: Bool,
    req_type: Atom,
    actual_type_return: *Atom,
    actual_format_return: *c_int,
    nitems_return: *c_ulong,
    bytes_after_return: *c_ulong,
    prop_return: *?[*]u8,
) c_int;

pub extern "X11" fn XInternAtom(display: *Display, atom_name: [*:0]const u8, only_if_exists: Bool) Atom;
pub extern "X11" fn XDefaultRootWindow(display: *Display) Window;
pub extern "X11" fn XFree(data: *anyopaque) c_int;

pub fn getCardinal(display: *Display, window: Window, property_name: [*:0]const u8) ?c_ulong {
    const prop: Atom = XInternAtom(display, property_name, 0);

    var actual_type: Atom = undefined;
    var actual_format: c_int = undefined;
    var nitems: c_ulong = undefined;
    var bytes_return: c_ulong = undefined;
    var prop_return: ?[*]u8 = null;

    const success: c_int = XGetWindowProperty(
        display,
        window,
        prop,
        0,
        1,
        0,
        XA_CARDINAL,
        &actual_type,
        &actual_format,
        &nitems,
        &bytes_return,
        &prop_return,
    );

    // 0 for Success status
    if (success != 0 or prop_return == null) {
        return null;
    }
    defer _ = XFree(prop_return.?);
    if (actual_type != XA_CARDINAL or actual_format != 32 or nitems < 1) {
        return null;
    }

    const vals: [*]c_ulong = @ptrCast(@alignCast(prop_return.?));
    return vals[0];
}

pub fn getWorkArea(display: *Display) ?[4]c_ulong {
    const root: Window = XDefaultRootWindow(display);

    const desktop: c_ulong = getCardinal(display, root, "_NET_CURRENT_DESKTOP") orelse 0;

    const prop: Atom = XInternAtom(display, "_NET_WORKAREA", 0);

    var actual_type: Atom = undefined;
    var actual_format: c_int = undefined;
    var nitems: c_ulong = undefined;
    var bytes_return: c_ulong = undefined;
    var prop_return: ?[*]u8 = null;
    const success = XGetWindowProperty(
        display,
        root,
        prop,
        @intCast(desktop * 4),
        4,
        0,
        XA_CARDINAL,
        &actual_type,
        &actual_format,
        &nitems,
        &bytes_return,
        &prop_return,
    );
    if (success != 0 or prop_return == null) {
        return null;
    }
    defer _ = XFree(prop_return.?);

    if (actual_type != XA_CARDINAL or actual_format != 32 or nitems < 1) {
        return null;
    }

    const v: [*]const c_ulong = @ptrCast(@alignCast(prop_return.?));
    return .{ v[0], v[1], v[2], v[3] }; // x, y, width, height
}
// End X11 =================
