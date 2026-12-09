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

    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = exe.root_module })).step);

    if (target.result.os.tag == .windows) {
        const touch = addEdgetouch(b, "edgetouch", target, optimize);
        b.installArtifact(touch);
        test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = touch.root_module })).step);
        const run_touch = b.addRunArtifact(touch);
        run_touch.addPassthruArgs();
        b.step("run-touch", "Run edgetouch").dependOn(&run_touch.step);
    }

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
    const touch = addEdgetouch(b, "edgetouch-windows-x64", b.resolveTargetQuery(targets[0].query), .ReleaseSmall);
    touch.root_module.strip = true;
    release.dependOn(&b.addInstallArtifact(touch, .{ .dest_dir = .{ .override = .{ .custom = "release" } } }).step);
}

fn addEdgetouch(b: *std.Build, name: []const u8, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const exe = b.addExecutable(.{
        .name = name,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/edgetouch.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    exe.subsystem = .windows;
    return exe;
}
