const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

const DWORD = u32;
const HKEY = std.os.windows.HKEY;
const HKLM = std.os.windows.HKEY_LOCAL_MACHINE;
const KEY_READ: DWORD = 0x20019;
const KEY_SET_VALUE: DWORD = 0x0002;
const REG_BINARY: DWORD = 3;

extern "advapi32" fn RegOpenKeyExW(key: HKEY, sub: [*:0]const u16, opts: DWORD, sam: DWORD, out: *HKEY) callconv(.winapi) i32;
extern "advapi32" fn RegEnumKeyExW(key: HKEY, index: DWORD, name: [*]u16, name_len: *DWORD, reserved: ?*DWORD, class: ?[*]u16, class_len: ?*DWORD, time: ?*anyopaque) callconv(.winapi) i32;
extern "advapi32" fn RegQueryValueExW(key: HKEY, name: [*:0]const u16, reserved: ?*DWORD, kind: ?*DWORD, data: ?[*]u8, len: ?*DWORD) callconv(.winapi) i32;
extern "advapi32" fn RegCreateKeyExW(key: HKEY, sub: [*:0]const u16, reserved: DWORD, class: ?[*:0]const u16, opts: DWORD, sam: DWORD, sa: ?*anyopaque, out: *HKEY, disposition: ?*DWORD) callconv(.winapi) i32;
extern "advapi32" fn RegSetValueExW(key: HKEY, name: [*:0]const u16, reserved: DWORD, kind: DWORD, data: [*]const u8, len: DWORD) callconv(.winapi) i32;
extern "advapi32" fn RegDeleteKeyW(key: HKEY, sub: [*:0]const u16) callconv(.winapi) i32;
extern "advapi32" fn RegCloseKey(key: HKEY) callconv(.winapi) i32;

extern "cfgmgr32" fn CM_Locate_DevNodeW(devinst: *DWORD, id: [*:0]const u16, flags: u32) callconv(.winapi) u32;
extern "cfgmgr32" fn CM_Get_Parent(parent: *DWORD, devinst: DWORD, flags: u32) callconv(.winapi) u32;
extern "cfgmgr32" fn CM_Get_Device_IDW(devinst: DWORD, buf: [*]u16, len: u32, flags: u32) callconv(.winapi) u32;

const RECT = extern struct { left: i32, top: i32, right: i32, bottom: i32 };
const MONITORINFO = extern struct { cb: DWORD, monitor: RECT, work: RECT, flags: DWORD };
const PHYSICAL_MONITOR = extern struct { handle: ?*anyopaque, description: [128]u16 };
const MonitorEnumProc = *const fn (?*anyopaque, ?*anyopaque, ?*RECT, isize) callconv(.winapi) c_int;
extern "user32" fn SetProcessDpiAwarenessContext(context: isize) callconv(.winapi) c_int;
extern "user32" fn EnumDisplayMonitors(hdc: ?*anyopaque, clip: ?*const RECT, proc: MonitorEnumProc, data: isize) callconv(.winapi) c_int;
extern "user32" fn GetMonitorInfoW(monitor: ?*anyopaque, info: *MONITORINFO) callconv(.winapi) c_int;
extern "dxva2" fn GetNumberOfPhysicalMonitorsFromHMONITOR(monitor: ?*anyopaque, count: *DWORD) callconv(.winapi) c_int;
extern "dxva2" fn GetPhysicalMonitorsFromHMONITOR(monitor: ?*anyopaque, count: DWORD, monitors: [*]PHYSICAL_MONITOR) callconv(.winapi) c_int;
extern "dxva2" fn GetVCPFeatureAndVCPFeatureReply(monitor: ?*anyopaque, code: u8, kind: ?*u32, current: *DWORD, maximum: *DWORD) callconv(.winapi) c_int;
extern "dxva2" fn DestroyPhysicalMonitors(count: DWORD, monitors: [*]PHYSICAL_MONITOR) callconv(.winapi) c_int;

const SHELLEXECUTEINFOW = extern struct {
    cbSize: DWORD,
    fMask: u32,
    hwnd: ?*anyopaque = null,
    lpVerb: ?[*:0]const u16 = null,
    lpFile: ?[*:0]const u16 = null,
    lpParameters: ?[*:0]const u16 = null,
    lpDirectory: ?[*:0]const u16 = null,
    nShow: c_int = 1,
    hInstApp: ?*anyopaque = null,
    lpIDList: ?*anyopaque = null,
    lpClass: ?[*:0]const u16 = null,
    hkeyClass: ?*anyopaque = null,
    dwHotKey: DWORD = 0,
    hIconOrMonitor: ?*anyopaque = null,
    hProcess: ?*anyopaque = null,
};
extern "shell32" fn IsUserAnAdmin() callconv(.winapi) c_int;
extern "shell32" fn ShellExecuteExW(info: *SHELLEXECUTEINFOW) callconv(.winapi) c_int;
extern "kernel32" fn WaitForSingleObject(handle: ?*anyopaque, ms: DWORD) callconv(.winapi) DWORD;
extern "kernel32" fn GetConsoleWindow() callconv(.winapi) ?*anyopaque;
extern "kernel32" fn GetConsoleProcessList(list: [*]DWORD, count: DWORD) callconv(.winapi) DWORD;
extern "user32" fn ShowWindow(hwnd: ?*anyopaque, cmd: c_int) callconv(.winapi) c_int;

pub fn ownsConsole() bool {
    var list: [4]DWORD = undefined;
    return GetConsoleProcessList(&list, list.len) == 1;
}

pub fn showConsole(visible: bool) void {
    _ = ShowWindow(GetConsoleWindow(), if (visible) 5 else 0);
}

const display_key = "SYSTEM\\CurrentControlSet\\Enum\\DISPLAY\\CRXED00";

fn wide(gpa: Allocator, s: []const u8) ![:0]u16 {
    return std.unicode.wtf8ToWtf16LeAllocZ(gpa, s);
}

pub fn instances(gpa: Allocator) ![]const []const u8 {
    var key: HKEY = undefined;
    if (RegOpenKeyExW(HKLM, try wide(gpa, display_key), 0, KEY_READ, &key) != 0) return &.{};
    defer _ = RegCloseKey(key);
    var list: std.ArrayList([]const u8) = .empty;
    var index: DWORD = 0;
    while (true) : (index += 1) {
        var name: [256]u16 = undefined;
        var len: DWORD = name.len;
        if (RegEnumKeyExW(key, index, &name, &len, null, null, null, null) != 0) break;
        try list.append(gpa, try std.unicode.utf16LeToUtf8Alloc(gpa, name[0..len]));
    }
    return list.items;
}

fn isPresent(gpa: Allocator, instance: []const u8) !bool {
    var devinst: DWORD = 0;
    const id = try std.fmt.allocPrint(gpa, "DISPLAY\\CRXED00\\{s}", .{instance});
    return CM_Locate_DevNodeW(&devinst, try wide(gpa, id), 0) == 0;
}

pub const PresentError = error{ NotConnected, SeveralConnected };

pub fn presentInstance(gpa: Allocator) ![]const u8 {
    var found: ?[]const u8 = null;
    for (try instances(gpa)) |instance| {
        if (!try isPresent(gpa, instance)) continue;
        if (found != null) return error.SeveralConnected;
        found = instance;
    }
    return found orelse error.NotConnected;
}

pub fn readEdid(gpa: Allocator, instance: []const u8) ![]u8 {
    const path = try std.fmt.allocPrint(gpa, "{s}\\{s}\\Device Parameters", .{ display_key, instance });
    var key: HKEY = undefined;
    if (RegOpenKeyExW(HKLM, try wide(gpa, path), 0, KEY_READ, &key) != 0) return error.NoEdidInRegistry;
    defer _ = RegCloseKey(key);
    const value = try wide(gpa, "EDID");
    var len: DWORD = 0;
    if (RegQueryValueExW(key, value, null, null, null, &len) != 0) return error.NoEdidInRegistry;
    const data = try gpa.alloc(u8, len);
    if (RegQueryValueExW(key, value, null, null, data.ptr, &len) != 0) return error.NoEdidInRegistry;
    return data[0..len];
}

pub fn writeOverride(gpa: Allocator, instance: []const u8, edid: []const u8) !void {
    const path = try std.fmt.allocPrint(gpa, "{s}\\{s}\\Device Parameters\\EDID_OVERRIDE", .{ display_key, instance });
    var key: HKEY = undefined;
    if (RegCreateKeyExW(HKLM, try wide(gpa, path), 0, null, 0, KEY_SET_VALUE, null, &key, null) != 0)
        return error.RegistryWriteFailed; // usually: not running as administrator
    defer _ = RegCloseKey(key);
    var block: usize = 0;
    while (block * 128 < edid.len) : (block += 1) {
        const name = try wide(gpa, try std.fmt.allocPrint(gpa, "{d}", .{block}));
        if (RegSetValueExW(key, name, 0, REG_BINARY, edid[block * 128 ..].ptr, 128) != 0) return error.RegistryWriteFailed;
    }
}

pub fn removeOverrides(gpa: Allocator) !usize {
    var removed: usize = 0;
    for (try instances(gpa)) |instance| {
        const path = try std.fmt.allocPrint(gpa, "{s}\\{s}\\Device Parameters\\EDID_OVERRIDE", .{ display_key, instance });
        switch (RegDeleteKeyW(HKLM, try wide(gpa, path))) {
            0 => removed += 1,
            2 => {}, // ERROR_FILE_NOT_FOUND: no override on this one
            else => return error.RegistryWriteFailed,
        }
    }
    return removed;
}

pub fn adapterId(gpa: Allocator, instance: []const u8) ![]const u8 {
    var devinst: DWORD = 0;
    const id = try std.fmt.allocPrint(gpa, "DISPLAY\\CRXED00\\{s}", .{instance});
    if (CM_Locate_DevNodeW(&devinst, try wide(gpa, id), 0) != 0) return error.AdapterNotFound;
    var parent: DWORD = 0;
    if (CM_Get_Parent(&parent, devinst, 0) != 0) return error.AdapterNotFound;
    var buf: [512]u16 = undefined;
    if (CM_Get_Device_IDW(parent, &buf, buf.len, 0) != 0) return error.AdapterNotFound;
    return std.unicode.utf16LeToUtf8Alloc(gpa, std.mem.sliceTo(&buf, 0));
}

pub fn restartAdapter(gpa: Allocator, io: Io, adapter: []const u8) !?[]const u8 {
    const result = try std.process.run(gpa, io, .{ .argv = &.{ "pnputil", "/restart-device", adapter } });
    if (!result.term.success()) return if (result.stdout.len > 0) result.stdout else result.stderr;
    // wait for the desktop to come back and for the monitor to answer DDC again (it lags a few seconds)
    try io.sleep(.fromSeconds(3), .awake);
    var waited: usize = 0;
    while (waited < 20) : (waited += 1) {
        if (edgeScreen()) |screen| if (screen.khz > 0) break;
        try io.sleep(.fromSeconds(1), .awake);
    }
    return null;
}

pub const Screen = struct { width: i32, height: i32, khz: f64, hz: f64 };
var found_screen: ?Screen = null;

fn monitorProc(monitor: ?*anyopaque, hdc: ?*anyopaque, rect: ?*RECT, data: isize) callconv(.winapi) c_int {
    _ = hdc;
    _ = rect;
    _ = data;
    var info: MONITORINFO = std.mem.zeroes(MONITORINFO);
    info.cb = @sizeOf(MONITORINFO);
    if (GetMonitorInfoW(monitor, &info) == 0) return 1;
    const width = info.monitor.right - info.monitor.left;
    const height = info.monitor.bottom - info.monitor.top;
    if (width != 2560 or height < 700 or height > 740) return 1;
    var screen: Screen = .{ .width = width, .height = height, .khz = 0, .hz = 0 };
    var count: DWORD = 0;
    if (GetNumberOfPhysicalMonitorsFromHMONITOR(monitor, &count) != 0 and count > 0) {
        var physical: [4]PHYSICAL_MONITOR = undefined;
        const n = @min(count, physical.len);
        if (GetPhysicalMonitorsFromHMONITOR(monitor, n, &physical) != 0) {
            var current: DWORD = 0;
            var maximum: DWORD = 0;
            // VCP 0xAC: horizontal frequency in Hz; 0xAE: vertical frequency in 0.01 Hz
            if (GetVCPFeatureAndVCPFeatureReply(physical[0].handle, 0xAC, null, &current, &maximum) != 0)
                screen.khz = @as(f64, @floatFromInt(current)) / 1000;
            if (GetVCPFeatureAndVCPFeatureReply(physical[0].handle, 0xAE, null, &current, &maximum) != 0)
                screen.hz = @as(f64, @floatFromInt(current)) / 100;
            _ = DestroyPhysicalMonitors(n, &physical);
        }
    }
    found_screen = screen;
    return 1;
}

pub fn edgeScreen() ?Screen {
    found_screen = null;
    _ = EnumDisplayMonitors(null, null, monitorProc, 0);
    return found_screen;
}

pub fn initDpi() void {
    _ = SetProcessDpiAwarenessContext(-4); // DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2
}

pub fn isAdmin() bool {
    return IsUserAnAdmin() != 0;
}

pub fn runElevated(gpa: Allocator, io: Io, arguments: []const u8) !bool {
    const self_path = try std.process.executablePathAlloc(io, gpa);
    var info: SHELLEXECUTEINFOW = .{
        .cbSize = @sizeOf(SHELLEXECUTEINFOW),
        .fMask = 0x40, // SEE_MASK_NOCLOSEPROCESS
        .lpVerb = try wide(gpa, "runas"),
        .lpFile = try wide(gpa, self_path),
        .lpParameters = try wide(gpa, arguments),
    };
    if (ShellExecuteExW(&info) == 0) return false;
    if (info.hProcess) |process| {
        _ = WaitForSingleObject(process, 0xFFFFFFFF);
        std.os.windows.CloseHandle(process);
    }
    return true;
}
