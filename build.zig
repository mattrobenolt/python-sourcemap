const std = @import("std");

const alloconda_build = @import("alloconda");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const alloconda = b.dependency("alloconda", .{
        .target = target,
        .optimize = optimize,
    });

    const bindings = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .strip = optimize != .debug,
    });
    bindings.addImport("alloconda", alloconda.module("alloconda"));

    const lib = alloconda_build.addPythonLibrary(b, .{
        .name = "_native",
        .root_module = bindings,
    });
    const lib_install = b.addInstallArtifact(lib, .{});
    b.getInstallStep().dependOn(&lib_install.step);

    const lib_step = b.step("lib", "Build the Python extension library");
    lib_step.dependOn(&lib_install.step);

    const testingx = b.dependency("testingx", .{ .target = target });

    const core = b.addModule("core", .{
        .root_source_file = b.path("src/core.zig"),
        .target = target,
        .optimize = optimize,
    });
    core.addImport("testingx", testingx.module("testingx"));

    const tests = b.addTest(.{
        .root_module = core,
        .test_runner = .{ .path = testingx.path("src/runner.zig"), .mode = .simple },
    });
    const run_tests = b.addRunArtifact(tests);
    run_tests.addPassthruArgs();
    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&run_tests.step);
}
