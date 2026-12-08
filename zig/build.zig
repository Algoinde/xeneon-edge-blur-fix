const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe = b.addExecutable(.{
        .name = "edgeedid",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    b.installArtifact(exe);

    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run edgeedid").dependOn(&run.step);

    const tests = b.addTest(.{ .root_module = exe.root_module });
    b.step("test", "Run unit tests").dependOn(&b.addRunArtifact(tests).step);

    const release = b.step("release", "Build release binaries for Windows, Linux and macOS");
    const targets = [_]struct { name: []const u8, query: std.Target.Query }{
        .{ .name = "windows-x64", .query = .{ .cpu_arch = .x86_64, .os_tag = .windows } },
        .{ .name = "linux-x64", .query = .{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .musl } },
        .{ .name = "macos-arm64", .query = .{ .cpu_arch = .aarch64, .os_tag = .macos } },
        .{ .name = "macos-x64", .query = .{ .cpu_arch = .x86_64, .os_tag = .macos } },
    };
    for (targets) |t| {
        const artifact = b.addExecutable(.{
            .name = b.fmt("edgeedid-{s}", .{t.name}),
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/main.zig"),
                .target = b.resolveTargetQuery(t.query),
                .optimize = .ReleaseSmall,
                .strip = true,
            }),
        });
        const install = b.addInstallArtifact(artifact, .{ .dest_dir = .{ .override = .{ .custom = "release" } } });
        release.dependOn(&install.step);
    }
}
