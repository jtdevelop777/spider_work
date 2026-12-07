const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{
        .default_target = .{
            .cpu_arch = .arm,
            .os_tag = .linux,
            .abi = .gnueabihf,
        },
    });
    const optimize = b.standardOptimizeOption(.{});

    const exe = b.addExecutable(.{
        .name = "spider_node",
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });

    exe.linkLibC();
    exe.linkLibCpp();
    exe.addIncludePath(b.path("."));
    exe.addIncludePath(b.path("third_party/zmq/include"));
    exe.addObjectFile(b.path("sqlite3.o"));
    exe.addObjectFile(b.path("third_party/zmq/lib/libzmq.a"));

    b.installArtifact(exe);
}


