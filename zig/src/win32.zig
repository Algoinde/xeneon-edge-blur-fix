const std = @import("std");
const windows = std.os.windows;

pub const HWND = windows.HWND;
pub const HANDLE = windows.HANDLE;
pub const HICON = windows.HICON;
pub const HMENU = windows.HMENU;
pub const HINSTANCE = windows.HINSTANCE;
pub const HKEY = windows.HKEY;
pub const HKCU = windows.HKEY_CURRENT_USER;
pub const HBITMAP = *opaque {};
pub const HHOOK = *opaque {};
pub const HWINEVENTHOOK = *opaque {};

pub fn lastErrorIs(err: windows.Win32Error) bool {
    return windows.GetLastError() == err;
}

pub const POINT = extern struct { x: i32 = 0, y: i32 = 0 };

pub const MSG = extern struct {
    hwnd: ?HWND,
    message: u32,
    wparam: usize,
    lparam: isize,
    time: u32,
    pt: POINT,
    private: u32,
};

pub const MSLLHOOKSTRUCT = extern struct {
    pt: POINT,
    mouse_data: u32,
    flags: u32,
    time: u32,
    extra_info: usize,
};

pub const WNDPROC = *const fn (HWND, u32, usize, isize) callconv(.winapi) isize;
pub const HOOKPROC = *const fn (c_int, usize, isize) callconv(.winapi) isize;
pub const WINEVENTPROC = *const fn (?HANDLE, u32, ?HWND, i32, i32, u32, u32) callconv(.winapi) void;

pub const WNDCLASSW = extern struct {
    style: u32 = 0,
    proc: WNDPROC,
    class_extra: i32 = 0,
    window_extra: i32 = 0,
    instance: ?HINSTANCE = null, // null: this binary
    icon: ?HICON = null,
    cursor: ?HANDLE = null,
    background: ?HANDLE = null,
    menu_name: ?[*:0]const u16 = null,
    class_name: [*:0]const u16,
};

pub const RAWINPUTDEVICE = extern struct { usage_page: u16, usage: u16, flags: u32, target: ?HWND };
pub const RAWINPUTHEADER = extern struct { kind: u32, size: u32, device: ?HANDLE, wparam: usize };

pub const SYSTEMTIME = extern struct {
    year: u16,
    month: u16,
    day_of_week: u16,
    day: u16,
    hour: u16,
    minute: u16,
    second: u16,
    milliseconds: u16,
};

pub const NOTIFYICONDATAW = extern struct {
    size: u32 = @sizeOf(NOTIFYICONDATAW),
    hwnd: ?HWND,
    id: u32,
    flags: u32,
    callback_message: u32 = 0,
    icon: ?HICON = null,
    tip: [128]u16 = @splat(0),
    state: u32 = 0,
    state_mask: u32 = 0,
    info: [256]u16 = @splat(0),
    version: u32 = 0,
    info_title: [64]u16 = @splat(0),
    info_flags: u32 = 0,
    guid: [16]u8 = @splat(0),
    balloon_icon: ?HICON = null,
};

pub const BITMAPINFOHEADER = extern struct {
    size: u32 = @sizeOf(BITMAPINFOHEADER),
    width: i32,
    height: i32,
    planes: u16 = 1,
    bit_count: u16 = 32,
    compression: u32 = 0, // BI_RGB
    size_image: u32 = 0,
    x_pels_per_meter: i32 = 0,
    y_pels_per_meter: i32 = 0,
    colors_used: u32 = 0,
    colors_important: u32 = 0,
};

pub const ICONINFO = extern struct {
    is_icon: i32,
    x_hotspot: u32 = 0,
    y_hotspot: u32 = 0,
    mask: ?HBITMAP,
    color: ?HBITMAP,
};

pub const WM_NULL = 0x0000;
pub const WM_INPUT = 0x00FF;
pub const WM_TIMER = 0x0113;
pub const WM_LBUTTONUP = 0x0202;
pub const WM_RBUTTONUP = 0x0205;
pub const WM_HOTKEY = 0x0312;
pub const WM_APP = 0x8000;
pub const WS_POPUP = 0x80000000;
pub const WH_MOUSE_LL = 14;
pub const EVENT_SYSTEM_FOREGROUND = 0x0003;
pub const WINEVENT_OUTOFCONTEXT = 0x0000;
pub const RIDEV_INPUTSINK = 0x00000100;
pub const RID_INPUT = 0x10000003;
pub const RIDI_DEVICENAME = 0x20000007;
pub const RIM_TYPEHID = 2;
pub const MOD_ALT = 0x0001;
pub const MOD_CONTROL = 0x0002;
pub const MOD_SHIFT = 0x0004;
pub const MOD_NOREPEAT = 0x4000;
pub const MF_STRING = 0x0000;
pub const MF_CHECKED = 0x0008;
pub const MF_SEPARATOR = 0x0800;
pub const TPM_RIGHTBUTTON = 0x0002;
pub const TPM_NONOTIFY = 0x0080;
pub const TPM_RETURNCMD = 0x0100;
pub const NIM_ADD = 0;
pub const NIM_MODIFY = 1;
pub const NIM_DELETE = 2;
pub const NIF_MESSAGE = 0x01;
pub const NIF_ICON = 0x02;
pub const NIF_TIP = 0x04;
pub const SM_CXSMICON = 49;
pub const MB_ICONERROR = 0x10;
pub const MB_ICONINFORMATION = 0x40;
pub const DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2: isize = -4;
pub const REG_SZ = 1;
pub const REG_DWORD = 4;
pub const RRF_RT_REG_SZ = 0x02;
pub const RRF_RT_REG_DWORD = 0x10;
pub const ATTACH_PARENT_PROCESS: u32 = std.math.maxInt(u32);
pub const GENERIC_WRITE = 0x40000000;
pub const FILE_SHARE_WRITE = 0x02;
pub const OPEN_EXISTING = 3;
pub const INVALID_HANDLE_VALUE: ?HANDLE = windows.INVALID_HANDLE_VALUE;

pub extern "user32" fn SetProcessDpiAwarenessContext(context: isize) callconv(.winapi) c_int;
pub extern "user32" fn RegisterClassW(class: *const WNDCLASSW) callconv(.winapi) u16;
pub extern "user32" fn CreateWindowExW(ex_style: u32, class: [*:0]const u16, title: [*:0]const u16, style: u32, x: i32, y: i32, width: i32, height: i32, parent: ?HWND, menu: ?HMENU, instance: ?HINSTANCE, param: ?*anyopaque) callconv(.winapi) ?HWND;
pub extern "user32" fn DefWindowProcW(hwnd: HWND, msg: u32, wparam: usize, lparam: isize) callconv(.winapi) isize;
pub extern "user32" fn RegisterWindowMessageW(name: [*:0]const u16) callconv(.winapi) u32;
pub extern "user32" fn GetMessageW(msg: *MSG, hwnd: ?HWND, min: u32, max: u32) callconv(.winapi) c_int;
pub extern "user32" fn TranslateMessage(msg: *const MSG) callconv(.winapi) c_int;
pub extern "user32" fn DispatchMessageW(msg: *const MSG) callconv(.winapi) isize;
pub extern "user32" fn PostMessageW(hwnd: ?HWND, msg: u32, wparam: usize, lparam: isize) callconv(.winapi) c_int;
pub extern "user32" fn PostQuitMessage(code: c_int) callconv(.winapi) void;
pub extern "user32" fn MessageBoxW(hwnd: ?HWND, text: [*:0]const u16, caption: [*:0]const u16, kind: u32) callconv(.winapi) c_int;
pub extern "user32" fn SetTimer(hwnd: ?HWND, id: usize, ms: u32, proc: ?*anyopaque) callconv(.winapi) usize;
pub extern "user32" fn KillTimer(hwnd: ?HWND, id: usize) callconv(.winapi) c_int;
pub extern "user32" fn RegisterHotKey(hwnd: ?HWND, id: c_int, modifiers: u32, key: u32) callconv(.winapi) c_int;

pub extern "user32" fn GetCursorPos(point: *POINT) callconv(.winapi) c_int;
pub extern "user32" fn SetCursorPos(x: i32, y: i32) callconv(.winapi) c_int;
pub extern "user32" fn SetWindowsHookExW(kind: c_int, proc: HOOKPROC, module: ?HINSTANCE, thread: u32) callconv(.winapi) ?HHOOK;
pub extern "user32" fn UnhookWindowsHookEx(hook: HHOOK) callconv(.winapi) c_int;
pub extern "user32" fn CallNextHookEx(hook: ?HHOOK, code: c_int, wparam: usize, lparam: isize) callconv(.winapi) isize;
pub extern "user32" fn SetWinEventHook(min: u32, max: u32, module: ?HINSTANCE, proc: WINEVENTPROC, process: u32, thread: u32, flags: u32) callconv(.winapi) ?HWINEVENTHOOK;
pub extern "user32" fn UnhookWinEvent(hook: ?HWINEVENTHOOK) callconv(.winapi) c_int;
pub extern "user32" fn RegisterRawInputDevices(devices: [*]const RAWINPUTDEVICE, count: u32, size: u32) callconv(.winapi) c_int;
pub extern "user32" fn GetRawInputData(raw: isize, command: u32, data: ?*anyopaque, size: *u32, header_size: u32) callconv(.winapi) u32;
pub extern "user32" fn GetRawInputDeviceInfoW(device: ?HANDLE, command: u32, data: ?*anyopaque, size: *u32) callconv(.winapi) u32;

pub extern "user32" fn GetForegroundWindow() callconv(.winapi) ?HWND;
pub extern "user32" fn SetForegroundWindow(hwnd: HWND) callconv(.winapi) c_int;
pub extern "user32" fn IsWindow(hwnd: HWND) callconv(.winapi) c_int;
pub extern "user32" fn GetWindowThreadProcessId(hwnd: HWND, process: ?*u32) callconv(.winapi) u32;
pub extern "user32" fn AttachThreadInput(from: u32, to: u32, attach: c_int) callconv(.winapi) c_int;

pub extern "user32" fn CreatePopupMenu() callconv(.winapi) ?HMENU;
pub extern "user32" fn DestroyMenu(menu: HMENU) callconv(.winapi) c_int;
pub extern "user32" fn AppendMenuW(menu: HMENU, flags: u32, id: usize, text: ?[*:0]const u16) callconv(.winapi) c_int;
pub extern "user32" fn TrackPopupMenu(menu: HMENU, flags: u32, x: i32, y: i32, reserved: c_int, hwnd: HWND, rect: ?*const anyopaque) callconv(.winapi) c_int;
pub extern "user32" fn GetSystemMetrics(index: c_int) callconv(.winapi) c_int;
pub extern "user32" fn CreateIconIndirect(info: *const ICONINFO) callconv(.winapi) ?HICON;

pub extern "gdi32" fn CreateDIBSection(hdc: ?HANDLE, info: *const BITMAPINFOHEADER, usage: u32, bits: *?*anyopaque, section: ?HANDLE, offset: u32) callconv(.winapi) ?HBITMAP;
pub extern "gdi32" fn CreateBitmap(width: i32, height: i32, planes: u32, bit_count: u32, bits: ?*const anyopaque) callconv(.winapi) ?HBITMAP;
pub extern "gdi32" fn DeleteObject(object: HBITMAP) callconv(.winapi) c_int;

pub extern "shell32" fn Shell_NotifyIconW(message: u32, data: *const NOTIFYICONDATAW) callconv(.winapi) c_int;

pub extern "advapi32" fn RegGetValueW(key: HKEY, sub: ?[*:0]const u16, name: ?[*:0]const u16, flags: u32, kind: ?*u32, data: ?*anyopaque, len: ?*u32) callconv(.winapi) i32;
pub extern "advapi32" fn RegSetKeyValueW(key: HKEY, sub: ?[*:0]const u16, name: ?[*:0]const u16, kind: u32, data: ?*const anyopaque, len: u32) callconv(.winapi) i32;
pub extern "advapi32" fn RegDeleteKeyValueW(key: HKEY, sub: ?[*:0]const u16, name: ?[*:0]const u16) callconv(.winapi) i32;

pub extern "kernel32" fn GetLocalTime(time: *SYSTEMTIME) callconv(.winapi) void;
pub extern "kernel32" fn Beep(frequency: u32, ms: u32) callconv(.winapi) c_int;
pub extern "kernel32" fn CreateMutexW(attributes: ?*anyopaque, owned: c_int, name: [*:0]const u16) callconv(.winapi) ?HANDLE;
pub extern "kernel32" fn AttachConsole(process: u32) callconv(.winapi) c_int;
pub extern "kernel32" fn AllocConsole() callconv(.winapi) c_int;
pub extern "kernel32" fn CreateFileW(name: [*:0]const u16, access: u32, share: u32, security: ?*anyopaque, disposition: u32, flags: u32, template: ?HANDLE) callconv(.winapi) ?HANDLE;
pub extern "kernel32" fn WriteFile(file: HANDLE, data: [*]const u8, len: u32, written: ?*u32, overlapped: ?*anyopaque) callconv(.winapi) c_int;
