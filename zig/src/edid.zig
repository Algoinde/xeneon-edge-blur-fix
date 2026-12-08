const std = @import("std");
const Io = std.Io;

pub const Timing = struct {
    h_active: u16,
    h_front: u16,
    h_sync: u16,
    h_back: u16,
    v_active: u16,
    v_front: u16,
    v_sync: u16,
    v_back: u16,
    pixel_clock_khz: u32,
    hsync_positive: bool,
    vsync_positive: bool,

    pub fn hTotal(t: Timing) u32 {
        return @as(u32, t.h_active) + t.h_front + t.h_sync + t.h_back;
    }

    pub fn vTotal(t: Timing) u32 {
        return @as(u32, t.v_active) + t.v_front + t.v_sync + t.v_back;
    }

    pub fn hFreqKhz(t: Timing) f64 {
        return @as(f64, @floatFromInt(t.pixel_clock_khz)) / @as(f64, @floatFromInt(t.hTotal()));
    }

    pub fn refreshHz(t: Timing) f64 {
        return t.hFreqKhz() * 1000 / @as(f64, @floatFromInt(t.vTotal()));
    }

    pub fn format(t: Timing, w: *Io.Writer) Io.Writer.Error!void {
        const mhz = @as(f64, @floatFromInt(t.pixel_clock_khz)) / 1000;
        try w.print("{d}x{d}, total {d}x{d}, {d:.2} MHz, {d:.2} kHz, {d:.2} Hz", .{
            t.h_active, t.v_active, t.hTotal(), t.vTotal(), mhz, t.hFreqKhz(), t.refreshHz(),
        });
    }
};

pub const DetailedTiming = packed struct(u144) {
    pixel_clock: u16,
    h_active_lo: u8,
    h_blank_lo: u8,
    h_blank_hi: u4,
    h_active_hi: u4,
    v_active_lo: u8,
    v_blank_lo: u8,
    v_blank_hi: u4,
    v_active_hi: u4,
    h_front_lo: u8,
    h_sync_lo: u8,
    v_sync_lo: u4,
    v_front_lo: u4,
    v_sync_hi: u2,
    v_front_hi: u2,
    h_sync_hi: u2,
    h_front_hi: u2,
    h_size_mm_lo: u8,
    v_size_mm_lo: u8,
    v_size_mm_hi: u4,
    h_size_mm_hi: u4,
    h_border: u8,
    v_border: u8,
    flags: Flags,

    pub const Flags = packed struct(u8) {
        stereo_low: u1,
        hsync_positive: bool, // for digital separate sync
        vsync_positive: bool, // for digital separate sync
        sync: Sync,
        stereo_high: u2,
        interlaced: bool,

        pub const Sync = enum(u2) { analog_composite, bipolar_analog_composite, digital_composite, digital_separate };
    };

    pub fn fromBytes(bytes: *const [18]u8) DetailedTiming {
        return @fromBackingInt(std.mem.readInt(u144, bytes, .little));
    }

    pub fn toBytes(d: DetailedTiming) [18]u8 {
        var bytes: [18]u8 = undefined;
        std.mem.writeInt(u144, &bytes, @backingInt(d), .little);
        return bytes;
    }

    pub fn timing(d: DetailedTiming) Timing {
        const h_active = join(u4, d.h_active_hi, d.h_active_lo);
        const v_active = join(u4, d.v_active_hi, d.v_active_lo);
        const h_front = join(u2, d.h_front_hi, d.h_front_lo);
        const h_sync = join(u2, d.h_sync_hi, d.h_sync_lo);
        const v_front = join(u2, d.v_front_hi, d.v_front_lo);
        const v_sync = join(u2, d.v_sync_hi, d.v_sync_lo);
        return .{
            .h_active = h_active,
            .h_front = h_front,
            .h_sync = h_sync,
            .h_back = join(u4, d.h_blank_hi, d.h_blank_lo) -| (h_front + h_sync),
            .v_active = v_active,
            .v_front = v_front,
            .v_sync = v_sync,
            .v_back = join(u4, d.v_blank_hi, d.v_blank_lo) -| (v_front + v_sync),
            .pixel_clock_khz = @as(u32, d.pixel_clock) * 10,
            .hsync_positive = d.flags.hsync_positive,
            .vsync_positive = d.flags.vsync_positive,
        };
    }

    pub fn withTiming(d: DetailedTiming, t: Timing) DetailedTiming {
        var r = d;
        const h_blank = t.h_front + t.h_sync + t.h_back;
        const v_blank = t.v_front + t.v_sync + t.v_back;
        r.pixel_clock = @intCast(t.pixel_clock_khz / 10);
        r.h_active_lo, r.h_active_hi = split(u4, t.h_active);
        r.h_blank_lo, r.h_blank_hi = split(u4, h_blank);
        r.v_active_lo, r.v_active_hi = split(u4, t.v_active);
        r.v_blank_lo, r.v_blank_hi = split(u4, v_blank);
        r.h_front_lo, r.h_front_hi = split(u2, t.h_front);
        r.h_sync_lo, r.h_sync_hi = split(u2, t.h_sync);
        r.v_front_lo, r.v_front_hi = splitNibble(t.v_front);
        r.v_sync_lo, r.v_sync_hi = splitNibble(t.v_sync);
        r.flags = .{
            .stereo_low = 0,
            .hsync_positive = t.hsync_positive,
            .vsync_positive = t.vsync_positive,
            .sync = .digital_separate,
            .stereo_high = 0,
            .interlaced = false,
        };
        return r;
    }

    fn join(comptime Hi: type, hi: Hi, lo: anytype) u16 {
        return @as(u16, hi) << @bitSizeOf(@TypeOf(lo)) | lo;
    }

    fn split(comptime Hi: type, value: u16) struct { u8, Hi } {
        return .{ @truncate(value), @truncate(value >> 8) };
    }

    fn splitNibble(value: u16) struct { u4, u2 } {
        return .{ @truncate(value), @truncate(value >> 4) };
    }
};

pub const Descriptor = extern union {
    bytes: [18]u8,
    display: Display,

    pub const Display = extern struct {
        zero: [3]u8,
        tag: Tag,
        reserved: u8,
        text: [13]u8,

        pub const Tag = enum(u8) { serial = 0xff, text = 0xfe, range_limits = 0xfd, name = 0xfc, _ };
    };

    pub fn isDisplay(d: *const Descriptor) bool {
        return std.mem.allEqual(u8, &d.display.zero, 0);
    }
};

pub const Block = extern struct {
    header: [8]u8,
    vendor_product: [4]u8,
    serial: [4]u8,
    week: u8,
    year: u8,
    version: u8,
    revision: u8,
    basic_parameters: [5]u8,
    chromaticity: [10]u8,
    established_timings: [3]u8,
    standard_timings: [16]u8,
    descriptors: [4]Descriptor,
    extension_count: u8,
    checksum: u8,

    pub const magic = [8]u8{ 0x00, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x00 };

    comptime {
        std.debug.assert(@sizeOf(Block) == 128);
    }

    pub fn of(bytes: anytype) ?switch (@TypeOf(bytes)) {
        []u8 => *Block,
        else => *const Block,
    } {
        if (bytes.len < 128 or bytes.len % 128 != 0) return null;
        const block = std.mem.bytesAsValue(Block, bytes[0..128]);
        return if (std.mem.eql(u8, &block.header, &magic)) block else null;
    }

    pub fn checksumOk(b: *const Block) bool {
        return byteSum(b) == 0;
    }

    pub fn fixChecksum(b: *Block) void {
        b.checksum = 0;
        b.checksum = 0 -% byteSum(b);
    }

    pub fn preferred(b: *const Block) DetailedTiming {
        return .fromBytes(&b.descriptors[0].bytes);
    }

    pub fn setPreferred(b: *Block, d: DetailedTiming) void {
        b.descriptors[0].bytes = d.toBytes();
    }

    pub fn text(b: *const Block, tag: Descriptor.Display.Tag) ?[]const u8 {
        for (&b.descriptors) |*d| {
            if (!d.isDisplay() or d.display.tag != tag) continue;
            const raw: []const u8 = &d.display.text;
            return std.mem.trimEnd(u8, raw[0 .. std.mem.indexOfScalar(u8, raw, '\n') orelse raw.len], " \x00");
        }
        return null;
    }

    pub fn stripSerial(b: *Block) void {
        b.serial = @splat(0);
        for (&b.descriptors) |*d| {
            if (d.isDisplay() and d.display.tag == .serial) d.display.text = "0\n           ".*;
        }
        b.fixChecksum();
    }

    fn byteSum(b: *const Block) u8 {
        var sum: u8 = 0;
        for (std.mem.asBytes(b)) |byte| sum +%= byte;
        return sum;
    }
};

test "descriptor rt and decode" {
    const bytes = [18]u8{ 0xe8, 0x35, 0x00, 0xa6, 0xa0, 0xd0, 0x78, 0x20, 0x30, 0x20, 0x85, 0x00, 0x6c, 0x71, 0x10, 0x00, 0x00, 0x1a };
    const d: DetailedTiming = .fromBytes(&bytes);
    try std.testing.expectEqualSlices(u8, &bytes, &d.toBytes());
    const t = d.timing();
    try std.testing.expectEqual(2560, t.h_active);
    try std.testing.expectEqual(720, t.v_active);
    try std.testing.expectEqual(2726, t.hTotal());
    try std.testing.expectEqual(840, t.vTotal());
    try std.testing.expectEqual(138000, t.pixel_clock_khz);
    try std.testing.expect(t.hsync_positive and !t.vsync_positive);
    try std.testing.expectEqualSlices(u8, &bytes, &d.withTiming(t).toBytes());
}
