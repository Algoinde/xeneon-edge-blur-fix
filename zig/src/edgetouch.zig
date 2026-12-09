const std = @import("std");
const w = @import("win32.zig");

const L = std.unicode.wtf8ToWtf16LeStringLiteral;

const restore_delay_ms = 120;

const recheck_delays_ms = [_]u32{ 50, 100, 200, 400 };

const hold_ms = 200;

const hold_slop_px = 25;

const foreground_grace_ms = 500;

const digitizer_per_px: [2]f32 = .{ 16384.0 / 2560.0, 8192.0 / 720.0 };

const ExtraInfo = packed struct(u32) {
    _: u7,
    touch: bool,
    signature: u24,

    const pen_or_touch = 0xFF5157;

    fn isTouch(extra: usize) bool {
        const info: ExtraInfo = @bitCast(@as(u32, @truncate(extra)));
        return info.signature == pen_or_touch and info.touch;
    }
};

const TouchReport = extern struct {
    report_id: u8,
    contact: packed struct(u8) { tip: bool, _: u7 },
    x: u16,
    y: u16,

    fn parse(bytes: []const u8) ?TouchReport {
        if (bytes.len < @sizeOf(TouchReport)) return null;
        return std.mem.bytesToValue(TouchReport, bytes[0..@sizeOf(TouchReport)]);
    }
};

const Session = struct {
    pointer: w.POINT,
    window: ?w.HWND,
    keep_focus: bool = false,
};

const Press = struct { start: std.Io.Timestamp, x0: u16, y0: u16, moved_px: f32 = 0 };

var window: w.HWND = undefined;
var session: ?Session = null;
var press: ?Press = null;
var raw_tip_down = false;
var last_real: w.POINT = .{};
var recheck: ?struct { pointer: w.POINT, stage: usize } = null;

const Feature = enum {
    pointer,
    focus,

    fn key(f: Feature) u32 {
        return switch (f) {
            .pointer => 'R',
            .focus => 'F',
        };
    }

    fn settingName(f: Feature) [*:0]const u16 {
        return switch (f) {
            .pointer => L("pointer"),
            .focus => L("focus"),
        };
    }

    fn menuLabel(f: Feature) [*:0]const u16 {
        return switch (f) {
            .pointer => L("Enable cursor touch-return\tCtrl+Shift+Alt+R"),
            .focus => L("Enable focus touch-return\tCtrl+Shift+Alt+F"),
        };
    }

    fn tones(f: Feature, on: bool) [2]u32 {
        const pair: [2]u32 = switch (f) {
            .pointer => .{ 440, 660 },
            .focus => .{ 660, 990 },
        };
        return if (on) pair else .{ pair[1], pair[0] };
    }
};
var enabled: std.EnumArray(Feature, bool) = .init(.{ .pointer = true, .focus = false });
var edge_touch_devices: std.AutoHashMapUnmanaged(usize, bool) = .empty;
var gpa: std.mem.Allocator = undefined;
var io: std.Io = undefined;

var fg_previous: ?w.HWND = null;
var fg_current: ?w.HWND = null;
var fg_changed: ?std.Io.Timestamp = null; // null: not caused by a touch
var fg_ours: ?w.HWND = null;

const timer_restore = 1;
const timer_recheck = 2;
const msg_tray = w.WM_APP + 1;
var msg_taskbar_created: u32 = 0;

var console: ?w.HANDLE = null;

fn log(comptime fmt: []const u8, args: anytype) void {
    const handle = console orelse return;
    var t: w.SYSTEMTIME = undefined;
    w.GetLocalTime(&t);
    var buf: [512]u8 = undefined;
    const line = std.fmt.bufPrint(&buf, "{d:0>2}:{d:0>2}:{d:0>2}.{d:0>3} " ++ fmt ++ "\r\n", .{ t.hour, t.minute, t.second, t.milliseconds } ++ args) catch return;
    _ = w.WriteFile(handle, line.ptr, @intCast(line.len), null, null);
}

fn touchEvent(down: bool, source: []const u8) void {
    if (session == null) {
        session = .{ .pointer = last_real, .window = foregroundBeforeTouch() };
        recheck = null;
        _ = w.KillTimer(window, timer_recheck);
        log("touch ({s}), saved pointer {d},{d}", .{ source, last_real.x, last_real.y });
    }
    if (down) {
        _ = w.KillTimer(window, timer_restore);
    } else {
        _ = w.SetTimer(window, timer_restore, restore_delay_ms, null);
    }
}

fn restore() void {
    _ = w.KillTimer(window, timer_restore);
    const s = session orelse return;
    session = null;
    if (enabled.get(.focus) and !s.keep_focus) if (s.window) |previous| refocus(previous);
    if (!enabled.get(.pointer)) return;
    _ = w.SetCursorPos(s.pointer.x, s.pointer.y);
    log("restored pointer to {d},{d}", .{ s.pointer.x, s.pointer.y });
    recheck = .{ .pointer = s.pointer, .stage = 0 };
    _ = w.SetTimer(window, timer_recheck, recheck_delays_ms[0], null);
}

fn recheckPointer() void {
    _ = w.KillTimer(window, timer_recheck);
    const r = &(recheck orelse return);

    if (session != null or !std.meta.eql(last_real, r.pointer)) {
        recheck = null;
        return;
    }
    var now: w.POINT = .{};
    _ = w.GetCursorPos(&now);
    if (!std.meta.eql(now, r.pointer)) {
        _ = w.SetCursorPos(r.pointer.x, r.pointer.y);
        log("pointer had jumped to {d},{d}; put it back", .{ now.x, now.y });
    }
    r.stage += 1;
    if (r.stage < recheck_delays_ms.len) {
        _ = w.SetTimer(window, timer_recheck, recheck_delays_ms[r.stage], null);
    } else recheck = null;
}

fn trackPress(report: TouchReport) void {
    const tip = report.contact.tip;
    if (tip and press == null) press = .{ .start = .now(io, .awake), .x0 = report.x, .y0 = report.y };
    const p = &(press orelse return);
    const dx = @as(f32, @floatFromInt(@abs(@as(i32, report.x) - p.x0))) / digitizer_per_px[0];
    const dy = @as(f32, @floatFromInt(@abs(@as(i32, report.y) - p.y0))) / digitizer_per_px[1];
    p.moved_px = @max(p.moved_px, dx, dy);
    if (tip) return;
    const held = p.start.untilNow(io, .awake).toMilliseconds();
    const long_press = held >= hold_ms and p.moved_px <= hold_slop_px;
    if (session) |*s| s.keep_focus = long_press;
    log("lift after {d} ms, moved {d:.0} px: {s}", .{ held, p.moved_px, if (long_press) "long press, keeping focus" else "tap/drag" });
    press = null;
}

fn foregroundBeforeTouch() ?w.HWND {
    const now = w.GetForegroundWindow();
    if (now != fg_current) return fg_current;
    const recent = if (fg_changed) |t| t.untilNow(io, .awake).toMilliseconds() < foreground_grace_ms else false;
    return if (recent) fg_previous else now;
}

fn refocus(target: w.HWND) void {
    const now = w.GetForegroundWindow();
    if (target == now or w.IsWindow(target) == 0) return;

    const me = std.os.windows.GetCurrentThreadId();
    const fg_thread = if (now) |hwnd| w.GetWindowThreadProcessId(hwnd, null) else 0;
    const attached = fg_thread != 0 and fg_thread != me and w.AttachThreadInput(me, fg_thread, 1) != 0;
    defer if (attached) {
        _ = w.AttachThreadInput(me, fg_thread, 0);
    };
    fg_ours = target;
    const ok = w.SetForegroundWindow(target) != 0;
    log("refocus {*}: {s}", .{ target, if (ok) "ok" else "refused" });
}

fn onForeground(_: ?w.HANDLE, _: u32, hwnd: ?w.HWND, _: i32, _: i32, _: u32, _: u32) callconv(.winapi) void {
    if (hwnd == null or hwnd == fg_current) return;
    const ours = hwnd == fg_ours;
    fg_ours = null;
    fg_previous = fg_current;
    fg_current = hwnd;

    fg_changed = if (ours) null else .now(io, .awake);
}

fn toggle(feature: Feature) void {
    const on = !enabled.get(feature);
    enabled.set(feature, on);
    saveSetting(feature.settingName(), @intFromBool(on));
    updateTray(.modify);
    log("{t} {s}", .{ feature, if (on) "on" else "off" });

    const thread = std.Thread.spawn(.{}, beep, .{feature.tones(on)}) catch return;
    thread.detach();
}

fn beep(tones: [2]u32) void {
    for (tones) |hz| _ = w.Beep(hz, 70);
}

fn mouseHook(code: c_int, wparam: usize, lparam: isize) callconv(.winapi) isize {
    if (code == 0) {
        const event: *const w.MSLLHOOKSTRUCT = @ptrFromInt(@as(usize, @bitCast(lparam)));
        if (ExtraInfo.isTouch(event.extra_info)) {
            touchEvent(wparam != w.WM_LBUTTONUP and wparam != w.WM_RBUTTONUP, "mouse");
        } else if (session == null) {
            last_real = event.pt;
        }
    }
    return w.CallNextHookEx(null, code, wparam, lparam);
}

fn isEdgeTouch(device: ?w.HANDLE) bool {
    const key = @intFromPtr(device);
    if (edge_touch_devices.get(key)) |known| return known;
    var name: [512]u16 = undefined;
    var len: u32 = name.len;
    const got = w.GetRawInputDeviceInfoW(device, w.RIDI_DEVICENAME, &name, &len);
    var utf8: [1024]u8 = undefined;
    const n = if (got > 0 and got <= name.len) std.unicode.wtf16LeToWtf8(&utf8, name[0..got]) else 0;
    const edge = std.ascii.findIgnoreCase(utf8[0..n], "VID_27C0") != null;
    edge_touch_devices.put(gpa, key, edge) catch {};
    log("touch device {s}: {s}", .{ utf8[0..n], if (edge) "XENEON EDGE, watching" else "not the EDGE, ignored" });
    return edge;
}

fn onRawInput(handle: isize) void {
    var buf: [1024]u8 align(@alignOf(w.RAWINPUTHEADER)) = undefined;
    var size: u32 = buf.len;
    const got = w.GetRawInputData(handle, w.RID_INPUT, &buf, &size, @sizeOf(w.RAWINPUTHEADER));
    if (got == std.math.maxInt(u32) or got < @sizeOf(w.RAWINPUTHEADER) + 8) return;
    const header: *const w.RAWINPUTHEADER = @ptrCast(&buf);
    if (header.kind != w.RIM_TYPEHID or !isEdgeTouch(header.device)) return;
    const hid = buf[@sizeOf(w.RAWINPUTHEADER)..got];
    const report_size = std.mem.readInt(u32, hid[0..4], .little);
    const count = std.mem.readInt(u32, hid[4..8], .little);
    if (report_size == 0) return;
    var reports = std.mem.window(u8, hid[8..], report_size, report_size);
    for (0..count) |_| {
        const report = TouchReport.parse(reports.next() orelse break) orelse continue;
        const tip = report.contact.tip;
        if (tip or raw_tip_down) {
            touchEvent(tip, "raw");
            trackPress(report);
        }
        raw_tip_down = tip;
    }
}

const menu_startup = 100;
const menu_exit = 101;

fn trayMenu() void {
    const menu = w.CreatePopupMenu() orelse return;
    defer _ = w.DestroyMenu(menu);
    for (std.enums.values(Feature)) |f| _ = w.AppendMenuW(menu, w.MF_STRING | checked(enabled.get(f)), 1 + @backingInt(f), f.menuLabel());
    _ = w.AppendMenuW(menu, w.MF_SEPARATOR, 0, null);
    _ = w.AppendMenuW(menu, w.MF_STRING | checked(startsWithWindows()), menu_startup, L("Start with Windows"));
    _ = w.AppendMenuW(menu, w.MF_SEPARATOR, 0, null);
    _ = w.AppendMenuW(menu, w.MF_STRING, menu_exit, L("Exit"));
    var at: w.POINT = .{};
    _ = w.GetCursorPos(&at);
    _ = w.SetForegroundWindow(window);
    const choice = w.TrackPopupMenu(menu, w.TPM_RETURNCMD | w.TPM_NONOTIFY | w.TPM_RIGHTBUTTON, at.x, at.y, 0, window, null);
    _ = w.PostMessageW(window, w.WM_NULL, 0, 0);
    switch (choice) {
        1...std.enums.values(Feature).len => toggle(@fromBackingInt(@intCast(choice - 1))),
        menu_startup => setStartWithWindows(!startsWithWindows()),
        menu_exit => w.PostQuitMessage(0),
        else => {},
    }
}

fn checked(on: bool) u32 {
    return if (on) w.MF_CHECKED else 0;
}

const TrayAction = enum(u32) { add = w.NIM_ADD, modify = w.NIM_MODIFY, delete = w.NIM_DELETE };

fn updateTray(action: TrayAction) void {
    var data: w.NOTIFYICONDATAW = .{
        .hwnd = window,
        .id = 1,
        .flags = w.NIF_MESSAGE | w.NIF_ICON | w.NIF_TIP,
        .callback_message = msg_tray,
        .icon = icons[@intFromBool(enabled.get(.pointer))][@intFromBool(enabled.get(.focus))],
    };
    const tip = switch (@as(u2, @intFromBool(enabled.get(.pointer))) << 1 | @intFromBool(enabled.get(.focus))) {
        0b11 => L("edgetouch: re-cursor and re-focus active"),
        0b10 => L("edgetouch: re-cursor active"),
        0b01 => L("edgetouch: re-focus active"),
        0b00 => L("edgetouch: off"),
    };
    @memcpy(data.tip[0..tip.len], tip);
    _ = w.Shell_NotifyIconW(@backingInt(action), &data);
}

var icons: [2][2]?w.HICON = .{ .{ null, null }, .{ null, null } };

fn makeIcon(solid: bool, filled: bool) ?w.HICON {
    const size: i32 = w.GetSystemMetrics(w.SM_CXSMICON);
    const n: usize = @intCast(size);
    var bits: ?[*]u32 = null;
    const info: w.BITMAPINFOHEADER = .{ .width = size, .height = -size };
    const color = w.CreateDIBSection(null, &info, 0, @ptrCast(&bits), null, 0) orelse return null;
    defer _ = w.DeleteObject(color);
    const mask = w.CreateBitmap(size, size, 1, 1, null) orelse return null;
    defer _ = w.DeleteObject(mask);
    drawIcon(bits.?[0 .. n * n], n, solid, filled);
    var icon_info: w.ICONINFO = .{ .is_icon = 1, .mask = mask, .color = color };
    return w.CreateIconIndirect(&icon_info);
}

pub fn drawIcon(bits: []u32, n: usize, solid: bool, filled: bool) void {
    const s: f32 = @floatFromInt(n);
    const center = s / 2;
    const radius = s * 0.36;
    const stroke = @max(1.5, s / 10);
    const dashes = 6;
    for (0..n) |row| for (0..n) |col| {
        const dx = @as(f32, @floatFromInt(col)) + 0.5 - center;
        const dy = @as(f32, @floatFromInt(row)) + 0.5 - center;
        const d = @sqrt(dx * dx + dy * dy);

        const along: f32 = if (solid) -s else blk: {
            const period = 2 * std.math.pi * radius / dashes;
            const arc = (std.math.atan2(dy, dx) + std.math.pi) * radius;
            break :blk @abs(@mod(arc, period) - period / 4) - period / 4;
        };

        const ring = std.math.clamp(stroke / 2 + 0.5 - @abs(d - radius), 0, 1) * std.math.clamp(0.5 - along, 0, 1);
        const dot: f32 = if (filled) std.math.clamp(radius * 0.55 + 0.5 - d, 0, 1) else 0;
        const white = @max(ring, dot);
        const ring_rim = std.math.clamp(stroke / 2 + 1.5 - @abs(d - radius), 0, 1) * std.math.clamp(1.5 - along, 0, 1);
        const rim = @max(ring_rim, if (filled) std.math.clamp(radius * 0.55 + 1.5 - d, 0, 1) else 0);
        const alpha = @max(white, rim * 0.6);
        const level = if (alpha > 0) white / alpha else 0;
        const a: u32 = @intFromFloat(alpha * 255);
        const v: u32 = @intFromFloat(alpha * level * 255 + alpha * (1 - level) * 40);
        bits[row * n + col] = a << 24 | v << 16 | v << 8 | v;
    };
}

const settings_key = L("Software\\edgetouch");
const run_key = L("Software\\Microsoft\\Windows\\CurrentVersion\\Run");

fn loadSetting(name: [*:0]const u16) ?u32 {
    var value: u32 = 0;
    var len: u32 = @sizeOf(u32);
    if (w.RegGetValueW(w.HKCU, settings_key, name, w.RRF_RT_REG_DWORD, null, @ptrCast(&value), &len) != 0) return null;
    return value;
}

fn saveSetting(name: [*:0]const u16, value: u32) void {
    _ = w.RegSetKeyValueW(w.HKCU, settings_key, name, w.REG_DWORD, @ptrCast(&value), @sizeOf(u32));
}

fn startsWithWindows() bool {
    var len: u32 = 0;
    return w.RegGetValueW(w.HKCU, run_key, L("edgetouch"), w.RRF_RT_REG_SZ, null, null, &len) == 0;
}

fn setStartWithWindows(on: bool) void {
    if (!on) {
        _ = w.RegDeleteKeyValueW(w.HKCU, run_key, L("edgetouch"));
        return;
    }
    const path = std.process.executablePathAlloc(io, gpa) catch return;
    defer gpa.free(path);
    const quoted = std.fmt.allocPrint(gpa, "\"{s}\"", .{path}) catch return;
    defer gpa.free(quoted);
    const command = std.unicode.wtf8ToWtf16LeAllocZ(gpa, quoted) catch return;
    defer gpa.free(command);
    _ = w.RegSetKeyValueW(w.HKCU, run_key, L("edgetouch"), w.REG_SZ, command.ptr, @intCast((command.len + 1) * 2));
}

fn windowProc(hwnd: w.HWND, msg: u32, wparam: usize, lparam: isize) callconv(.winapi) isize {
    switch (msg) {
        w.WM_INPUT => onRawInput(lparam),
        w.WM_TIMER => switch (wparam) {
            timer_restore => restore(),
            timer_recheck => recheckPointer(),
            else => {},
        },
        w.WM_HOTKEY => if (wparam < std.enums.values(Feature).len) toggle(@fromBackingInt(@intCast(wparam))),
        msg_tray => switch (@as(u32, @truncate(@as(usize, @bitCast(lparam))))) {
            w.WM_LBUTTONUP, w.WM_RBUTTONUP => trayMenu(),
            else => {},
        },
        else => {
            if (msg == msg_taskbar_created and msg != 0) updateTray(.add);
            return w.DefWindowProcW(hwnd, msg, wparam, lparam);
        },
    }
    return 0;
}

fn onOff(on: bool) []const u8 {
    return if (on) "on" else "off";
}

fn fatal(text: [*:0]const u16) noreturn {
    _ = w.MessageBoxW(null, text, L("edgetouch"), w.MB_ICONERROR);
    std.process.exit(1);
}

pub fn main(init: std.process.Init) !void {
    gpa = init.gpa;
    io = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    for (args[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--log")) {
            if (w.AttachConsole(w.ATTACH_PARENT_PROCESS) == 0) _ = w.AllocConsole();
            const handle = w.CreateFileW(L("CONOUT$"), w.GENERIC_WRITE, w.FILE_SHARE_WRITE, null, w.OPEN_EXISTING, 0, null);
            if (handle != w.INVALID_HANDLE_VALUE) console = handle;
        } else {
            _ = w.MessageBoxW(null, usage_wide, L("edgetouch"), w.MB_ICONINFORMATION);
            return;
        }
    }

    _ = w.CreateMutexW(null, 0, L("edgetouch-single-instance"));
    if (w.lastErrorIs(.ALREADY_EXISTS)) fatal(L("edgetouch is already running (see the tray)."));

    _ = w.SetProcessDpiAwarenessContext(w.DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    for (std.enums.values(Feature)) |f| if (loadSetting(f.settingName())) |on| enabled.set(f, on != 0);
    _ = w.GetCursorPos(&last_real);
    fg_current = w.GetForegroundWindow();
    icons = .{ .{ makeIcon(false, false), makeIcon(false, true) }, .{ makeIcon(true, false), makeIcon(true, true) } };

    const class: w.WNDCLASSW = .{ .proc = windowProc, .class_name = L("edgetouch") };
    if (w.RegisterClassW(&class) == 0) fatal(L("Could not register the window class."));

    window = w.CreateWindowExW(0, L("edgetouch"), L("edgetouch"), w.WS_POPUP, 0, 0, 0, 0, null, null, null, null) orelse
        fatal(L("Could not create the window."));
    msg_taskbar_created = w.RegisterWindowMessageW(L("TaskbarCreated"));

    const hook = w.SetWindowsHookExW(w.WH_MOUSE_LL, mouseHook, null, 0) orelse fatal(L("Could not install the mouse hook."));
    defer _ = w.UnhookWindowsHookEx(hook);
    const fg_hook = w.SetWinEventHook(w.EVENT_SYSTEM_FOREGROUND, w.EVENT_SYSTEM_FOREGROUND, null, onForeground, 0, 0, w.WINEVENT_OUTOFCONTEXT);
    defer _ = w.UnhookWinEvent(fg_hook);
    const touchscreen: w.RAWINPUTDEVICE = .{ .usage_page = 0x0D, .usage = 0x04, .flags = w.RIDEV_INPUTSINK, .target = window };
    if (w.RegisterRawInputDevices(@ptrCast(&touchscreen), 1, @sizeOf(w.RAWINPUTDEVICE)) == 0)
        log("raw touch registration failed; only touches that act as mouse clicks will be caught", .{});
    for (std.enums.values(Feature)) |f| {
        if (w.RegisterHotKey(window, @backingInt(f), w.MOD_ALT | w.MOD_CONTROL | w.MOD_SHIFT | w.MOD_NOREPEAT, f.key()) == 0)
            log("Ctrl+Shift+Alt+{c} is taken by another program; use the tray menu", .{@as(u8, @intCast(f.key()))});
    }

    updateTray(.add);
    defer updateTray(.delete);
    log("running: pointer return {s}, focus return {s}", .{ onOff(enabled.get(.pointer)), onOff(enabled.get(.focus)) });

    var msg: w.MSG = undefined;
    while (w.GetMessageW(&msg, null, 0, 0) > 0) {
        _ = w.TranslateMessage(&msg);
        _ = w.DispatchMessageW(&msg);
    }
}

const usage =
    \\edgetouch puts the cursor back where it was after you touched the XENEON EDGE.
    \\
    \\
    \\Ctrl+Shift+Alt+R    toggle cursor return
    \\Ctrl+Shift+Alt+F    toggle focus return
    \\
    \\edgetouch --log    log events into console
;
const usage_wide = blk: {
    @setEvalBranchQuota(20_000);
    break :blk L(usage);
};

test "touch signature in dwExtraInfo" {
    try std.testing.expect(ExtraInfo.isTouch(0xFF515780));
    try std.testing.expect(ExtraInfo.isTouch(0xFF515793));
    try std.testing.expect(!ExtraInfo.isTouch(0xFF515700));
    try std.testing.expect(!ExtraInfo.isTouch(0x00000080));
}

test "EDGE touch report" {
    const report = TouchReport.parse(&.{ 0x0d, 0x11, 0x65, 0x37, 0x66, 0x13, 0x00 }).?;
    try std.testing.expect(report.contact.tip);
    try std.testing.expectEqual(0x3765, report.x);
    try std.testing.expectEqual(0x1366, report.y);
    try std.testing.expectEqual(null, TouchReport.parse(&.{ 0x0d, 0x11 }));
}
