const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const native_os = builtin.os.tag;
const edid = @import("edid.zig");
const win = if (native_os == .windows) @import("windows.zig") else struct {};

const usage =
    \\edgeedid - Xeneon Edge EDID fix
    \\
    \\usage:
    \\    edgeedid help                               this.
    \\    edgeedid info   [--from FILE]               show EDID info: patched, stock or unknown
    \\    edgeedid apply  [--from FILE] [--force]     win: install the EDID override
    \\    edgeedid remove                             win: remove the override
    \\    edgeedid timing                             win: show the current monitor timing
    \\    edgeedid patch  [--from FILE] -o OUT.bin [--strip-serial] [--force]
    \\                                                produce a patched EDID file (for CRU, BetterDisplay, etc)
    \\
    \\Without --from, the EDID is read from the connected Edge. On Windows you can just double-click the file.
    \\Not affiliated with Corsair.
    \\
;

const edge_id = [4]u8{ 0x0e, 0x58, 0x00, 0xed }; // CRX + product 0x00ED (Windows: CRXED00)

/// The preferred timing every XENEON EDGE we know of ships with: 2560x720, 2726x840 total, 138 MHz, 60.27 Hz.
const stock: edid.DetailedTiming = .fromBytes(&.{ 0xe8, 0x35, 0x00, 0xa6, 0xa0, 0xd0, 0x78, 0x20, 0x30, 0x20, 0x85, 0x00, 0x6c, 0x71, 0x10, 0x00, 0x00, 0x1a });

/// What the scaler maps 1:1: H 2560 + 220/80/440 = 3300, V 719 + 5/5/20 = 749, 148.30 MHz (44.94 kHz, 60.00 Hz).
const fix: edid.Timing = .{
    .h_active = 2560,
    .h_front = 220,
    .h_sync = 80,
    .h_back = 440,
    .v_active = 719,
    .v_front = 5,
    .v_sync = 5,
    .v_back = 20,
    .pixel_clock_khz = 148300,
    .hsync_positive = true,
    .vsync_positive = true,
};

const Status = enum {
    not_edid,
    not_edge,
    original,
    patched,
    unknown,

    fn describe(s: Status) []const u8 {
        return switch (s) {
            .not_edid => "not an EDID",
            .not_edge => "not a XENEON EDGE EDID",
            .original => "stock",
            .patched => "patched",
            .unknown => "unknown timing (different firmware?)",
        };
    }
};

fn classify(bytes: []const u8) Status {
    const block = edid.Block.of(bytes) orelse return .not_edid;
    if (!std.mem.eql(u8, &block.vendor_product, &edge_id)) return .not_edge;
    const current = block.preferred();
    if (current == stock) return .original;
    if (current == current.withTiming(fix)) return .patched;
    return .unknown;
}

fn patched(gpa: Allocator, bytes: []const u8, strip_serial: bool) ![]u8 {
    const result = try gpa.dupe(u8, bytes);
    const block = edid.Block.of(result).?;
    block.setPreferred(block.preferred().withTiming(fix));
    block.fixChecksum();
    if (strip_serial) block.stripSerial();
    return result;
}

fn describeEdid(w: *Io.Writer, bytes: []const u8) !void {
    const block = edid.Block.of(bytes).?;
    try w.print("EDID {d} bytes, checksum {s}\n", .{ bytes.len, if (block.checksumOk()) "ok" else "BAD" });
    try w.print("  first timing: {f}\n", .{block.preferred().timing()});
    if (block.text(.name)) |name| try w.print("  name: {s}\n", .{name});
    if (block.text(.serial)) |serial| try w.print("  serial: {s}\n", .{serial});
    try w.print("  status: {s}\n", .{classify(bytes).describe()});
}

var out: *Io.Writer = undefined;
var stdin_reader: Io.File.Reader = undefined;
var pause_at_exit = false;

fn finish(code: u8) noreturn {
    if (pause_at_exit) {
        out.writeAll("\nPress Enter to close.") catch {};
        out.flush() catch {};
        _ = stdin_reader.interface.takeDelimiter('\n') catch {};
    }
    out.flush() catch {};
    std.process.exit(code);
}

fn fail(comptime fmt: []const u8, args: anytype) noreturn {
    out.print(fmt ++ "\n", args) catch {};
    finish(1);
}

fn ask(question: []const u8) bool {
    out.print("{s} [y/N] ", .{question}) catch {};
    out.flush() catch {};
    const line = (stdin_reader.interface.takeDelimiter('\n') catch return false) orelse return false;
    const answer = std.mem.trim(u8, line, " \r\t");
    return answer.len > 0 and (answer[0] == 'y' or answer[0] == 'Y');
}

const Command = enum { help, info, apply, remove, timing, patch };

const Options = struct {
    command: ?Command = null,
    from: ?[]const u8 = null,
    out_path: ?[]const u8 = null,
    strip_serial: bool = false,
    force: bool = false,
};

fn loadFile(gpa: Allocator, io: Io, path: []const u8) ![]u8 {
    const data = Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(1 << 20)) catch |err|
        fail("cannot read {s}: {t}", .{ path, err });
    if (data.len > 0 and data.len % 128 == 0 and data[0] == 0) return data;
    var digits: std.ArrayList(u8) = .empty;
    for (data) |c| if (std.ascii.isHex(c)) try digits.append(gpa, c);
    if (digits.items.len % 2 != 0) return data;
    const bytes = try gpa.alloc(u8, digits.items.len / 2);
    return std.fmt.hexToBytes(bytes, digits.items) catch data;
}

const Source = struct { bytes: []u8, where: []const u8, instance: ?[]const u8 = null };

fn isEdge(bytes: []const u8) bool {
    const block = edid.Block.of(bytes) orelse return false;
    return std.mem.eql(u8, &block.vendor_product, &edge_id);
}

fn readFromSystem(gpa: Allocator, io: Io) !Source {
    switch (native_os) {
        .windows => {
            const instance = win.presentInstance(gpa) catch |err| switch (err) {
                error.NotConnected => fail("XENEON EDGE (CRXED00) is not connected.", .{}),
                error.SeveralConnected => fail("Several XENEON EDGEs are connected; use --from FILE.", .{}),
                else => return err,
            };
            const bytes = try win.readEdid(gpa, instance);
            return .{ .bytes = bytes, .where = try std.fmt.allocPrint(gpa, "registry DISPLAY\\CRXED00\\{s}", .{instance}), .instance = instance };
        },
        .linux => {
            var dir = Io.Dir.cwd().openDir(io, "/sys/class/drm", .{ .iterate = true }) catch
                fail("cannot open /sys/class/drm; use --from FILE", .{});
            defer dir.close(io);
            var found: ?Source = null;
            var it = dir.iterate();
            while (try it.next(io)) |entry| {
                const path = try std.fmt.allocPrint(gpa, "/sys/class/drm/{s}/edid", .{entry.name});
                const bytes = Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(4096)) catch continue;
                if (!isEdge(bytes)) continue;
                if (found != null) fail("Several XENEON EDGEs are connected; use --from FILE.", .{});
                found = .{ .bytes = bytes, .where = path };
            }
            return found orelse fail("XENEON EDGE not found in /sys/class/drm; is it connected? Or use --from FILE.", .{});
        },
        .macos => {
            const result = try std.process.run(gpa, io, .{ .argv = &.{ "ioreg", "-lw0" }, .stdout_limit = .limited(256 << 20) });
            var found: ?Source = null;
            for ([_][]const u8{ "\"IODisplayEDID\" = <", "\"EDID\" = <" }) |marker| {
                var rest = result.stdout;
                while (std.mem.indexOf(u8, rest, marker)) |start| {
                    rest = rest[start + marker.len ..];
                    const end = std.mem.indexOfScalar(u8, rest, '>') orelse break;
                    const hex = rest[0..end];
                    if (hex.len < 256 or hex.len % 2 != 0) continue;
                    const bytes = std.fmt.hexToBytes(try gpa.alloc(u8, hex.len / 2), hex) catch continue;
                    if (!isEdge(bytes)) continue;
                    if (found) |f| if (!std.mem.eql(u8, f.bytes, bytes)) fail("Several XENEON EDGE EDIDs in ioreg; use --from FILE.", .{});
                    found = .{ .bytes = bytes, .where = "ioreg" };
                }
            }
            return found orelse fail("Could not read the EDID from ioreg. Export it (e.g. with BetterDisplay) and use --from FILE.", .{});
        },
        else => fail("Unsupported system; use --from FILE.", .{}),
    }
}

fn checkWindows() bool {
    const screen = win.edgeScreen() orelse {
        out.writeAll("XENEON EDGE desktop (2560 wide) not found\n") catch {};
        return false;
    };
    out.print("desktop {d}x{d}; monitor receives ", .{ screen.width, screen.height }) catch {};
    if (screen.khz > 0) out.print("{d:.2} kHz / {d:.2} Hz\n", .{ screen.khz, screen.hz }) catch {} else out.writeAll("(no timing report yet; run 'edgeedid timing' again)\n") catch {};
    const good = screen.height == 719 and (screen.khz == 0 or @abs(screen.khz - 44.94) < 0.1);
    out.print("{s}\n", .{if (good) "fixed timing active" else if (screen.height == 720) "fixed timing NOT active (stock timing)" else "fixed timing NOT active"}) catch {};
    return good;
}

fn restartAndCheck(gpa: Allocator, io: Io, instance: []const u8) !bool {
    const adapter = win.adapterId(gpa, instance) catch {
        try out.writeAll("could not find the graphics adapter; reboot to finish\n");
        return false;
    };
    try out.writeAll("restarting the graphics adapter (screens go black for a few seconds)...\n");
    try out.flush();
    if (try win.restartAdapter(gpa, io, adapter)) |message| {
        try out.print("adapter restart failed: {s}\nreboot to finish\n", .{std.mem.trim(u8, message, " \r\n")});
        return false;
    }
    return checkWindows();
}

fn requireAdmin() void {
    if (!win.isAdmin()) fail("This needs administrator rights: run it from an administrator terminal, or double-click edgeedid.exe.", .{});
}

fn cmdInfoPatchApply(gpa: Allocator, io: Io, opts: Options) !void {
    const source: Source = if (opts.from) |path| .{ .bytes = try loadFile(gpa, io, path), .where = path } else try readFromSystem(gpa, io);
    try out.print("read from {s}\n", .{source.where});
    const status = classify(source.bytes);
    if (status == .not_edid) fail("refusing: that is not an EDID (expected 128-512 bytes, binary or hex)", .{});
    try describeEdid(out, source.bytes);
    if (opts.command == .info) return;
    if (status == .not_edge) fail("refusing: not a XENEON EDGE EDID", .{});
    if (status == .unknown and !opts.force) fail(
        \\refusing: the first timing is neither the known original nor the fix, so this unit may have a
        \\different firmware. Please open an issue with the output of 'edgeedid info'; --force will patch anyway.
    , .{});
    const new = try patched(gpa, source.bytes, opts.strip_serial);
    try out.print("patched first timing: {f}\n", .{edid.Block.of(new).?.preferred().timing()});

    if (opts.command == .patch) {
        const path = opts.out_path orelse fail("patch needs -o OUT.bin", .{});
        Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = new }) catch |err| fail("cannot write {s}: {t}", .{ path, err });
        try out.print("wrote {s}\n", .{path});
        return;
    }
    if (native_os != .windows) unreachable else {
        requireAdmin();
        const instance = source.instance orelse (win.presentInstance(gpa) catch fail("XENEON EDGE is not connected", .{}));
        win.writeOverride(gpa, instance, new) catch fail("could not write the override to the registry", .{});
        try out.print("override written for DISPLAY\\CRXED00\\{s}\n", .{instance});
        if (!try restartAndCheck(gpa, io, instance)) finish(1);
    }
}

fn cmdRemove(gpa: Allocator, io: Io) !void {
    requireAdmin();
    const removed = win.removeOverrides(gpa) catch fail("could not delete the override (registry)", .{});
    try out.print("removed {d} override(s)\n", .{removed});
    const instance = win.presentInstance(gpa) catch return;
    _ = try restartAndCheck(gpa, io, instance);
}

// double click route
fn guided(gpa: Allocator, io: Io) !void {
    pause_at_exit = true;
    if (!win.isAdmin()) {
        const own_window = win.ownsConsole();
        if (own_window) win.showConsole(false) else {
            try out.writeAll("edgeedid needs administrator rights.\n");
            try out.flush();
        }
        const approved = try win.runElevated(gpa, io, "--guided");
        if (own_window and !approved) win.showConsole(true);
        if (!approved) fail("Administrator rights were not given, so exiting.", .{});
        std.process.exit(0);
    }
    try out.writeAll("XENEON EDGE sharpness fix\n\n");
    const source = try readFromSystem(gpa, io);
    try describeEdid(out, source.bytes);
    try out.writeAll("\n");
    switch (classify(source.bytes)) {
        .original => if (ask("Apply the fix?")) try cmdInfoPatchApply(gpa, io, .{ .command = .apply }),
        .patched => if (ask("The fix is installed. Remove it?")) try cmdRemove(gpa, io),
        .unknown => try out.writeAll("This screen's EDID has an unfamiliar timing, stopping.\n" ++
            "Please open an issue with the lines above.\n"),
        else => try out.writeAll("This doesn't look like a XENEON EDGE.\n"),
    }
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.arena.allocator();
    const io = init.io;
    var out_buffer: [4096]u8 = undefined;
    var stdout_writer = Io.File.stdout().writerStreaming(io, &out_buffer);
    out = &stdout_writer.interface;
    var in_buffer: [256]u8 = undefined;
    stdin_reader = Io.File.stdin().readerStreaming(io, &in_buffer);
    if (native_os == .windows) win.initDpi();

    const argv = try init.minimal.args.toSlice(gpa);
    if (argv.len < 2) {
        if (native_os == .windows) try guided(gpa, io) else try out.writeAll(usage);
        finish(0);
    }
    var opts: Options = .{};
    var i: usize = 1;
    while (i < argv.len) : (i += 1) {
        const arg = argv[i];
        if (std.mem.eql(u8, arg, "--from") or std.mem.eql(u8, arg, "-o") or std.mem.eql(u8, arg, "--out")) {
            i += 1;
            if (i >= argv.len) fail("{s} needs a file name", .{arg});
            if (std.mem.eql(u8, arg, "--from")) opts.from = argv[i] else opts.out_path = argv[i];
        } else if (std.mem.eql(u8, arg, "--strip-serial")) {
            opts.strip_serial = true;
        } else if (std.mem.eql(u8, arg, "--force")) {
            opts.force = true;
        } else if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "/?")) {
            opts.command = .help;
        } else if (std.mem.eql(u8, arg, "--pause")) {
            pause_at_exit = true;
        } else if (native_os == .windows and std.mem.eql(u8, arg, "--guided")) {
            if (native_os == .windows) try guided(gpa, io);
            finish(0);
        } else if (opts.command == null and arg[0] != '-') {
            opts.command = std.meta.stringToEnum(Command, arg) orelse fail("unknown command {s}\n\n{s}", .{ arg, usage });
        } else fail("unknown argument {s}\n\n{s}", .{ arg, usage });
    }

    switch (opts.command orelse .help) {
        .help => try out.writeAll(usage),
        .info, .patch => try cmdInfoPatchApply(gpa, io, opts),
        .apply, .remove, .timing => |cmd| if (native_os != .windows) {
            fail("'{t}' is Windows-only; see the README for your system.", .{cmd});
        } else switch (cmd) {
            .apply => try cmdInfoPatchApply(gpa, io, opts),
            .remove => try cmdRemove(gpa, io),
            .timing => if (!checkWindows()) finish(1),
            else => unreachable,
        },
    }
    finish(0);
}

test {
    _ = edid;
}

test "patching the stock EDID produces the fixed timing and nothing else" {
    const gpa = std.testing.allocator;
    var stock_edid: [128]u8 = @splat(0);
    const block = std.mem.bytesAsValue(edid.Block, &stock_edid);
    block.* = .{
        .header = edid.Block.magic,
        .vendor_product = edge_id,
        .serial = .{ 1, 1, 1, 1 },
        .week = 23,
        .year = 21,
        .version = 1,
        .revision = 3,
        .basic_parameters = @splat(0),
        .chromaticity = @splat(0),
        .established_timings = @splat(0),
        .standard_timings = @splat(1),
        .descriptors = .{ .{ .bytes = stock.toBytes() }, .{ .bytes = @splat(0) }, .{ .bytes = @splat(0) }, .{ .bytes = @splat(0) } },
        .extension_count = 0,
        .checksum = 0,
    };
    block.fixChecksum();
    try std.testing.expectEqual(Status.original, classify(&stock_edid));

    const new = try patched(gpa, &stock_edid, false);
    defer gpa.free(new);
    try std.testing.expectEqual(Status.patched, classify(new));
    try std.testing.expect(edid.Block.of(@as([]const u8, new)).?.checksumOk());
    const expected = [18]u8{ 0xee, 0x39, 0x00, 0xe4, 0xa2, 0xcf, 0x1e, 0x20, 0xdc, 0x50, 0x55, 0x00, 0x6c, 0x71, 0x10, 0x00, 0x00, 0x1e };
    try std.testing.expectEqualSlices(u8, &expected, new[54..72]);
    try std.testing.expectEqualSlices(u8, stock_edid[0..54], new[0..54]);
    try std.testing.expectEqualSlices(u8, stock_edid[72..127], new[72..127]);
}
