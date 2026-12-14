pub extern "user32" fn SystemParametersInfoW(
    action: c_uint,
    param: c_uint,
    pv: ?*anyopaque,
    ini: c_uint,
) callconv(.winapi) c_int;
