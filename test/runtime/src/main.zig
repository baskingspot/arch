const std = @import("std");
const print = std.debug.print;
const builtin = @import("builtin");

const arch = @import("arch");

pub fn main(init: std.process.Init) !void {
    _ = init;
    if (comptime builtin.os.tag != .macos or builtin.cpu.arch != .aarch64) {
        print("skip: not aarch64-macos\n", .{});
        return;
    }
    const info = arch.aarch64.detect();
    const required = [_]arch.aarch64.Feature{ .neon, .aes, .pmull, .sha3, .sha512 };
    for (required) |feature| {
        if (!info.has(feature)) {
            print("missing {s}\n", .{@tagName(feature)});
            return error.MissingFeature;
        }
    }
    print("aarch64-macos detect ok\n", .{});
}
