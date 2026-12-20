const std = @import("std");
const print = std.debug.print;
const builtin = @import("builtin");

extern fn libSum(bytes: [*]const u8, len: usize) callconv(.c) u64;
extern fn libTag() callconv(.c) u32;
extern fn libSelected() callconv(.c) bool;

var pre_tag: u32 = 0;
var pre_sum: u64 = 0;
var pre_selected: bool = true;

export fn preinitProbe() callconv(.c) void {
    var bytes: [100]u8 = undefined;
    for (&bytes, 0..) |*b, i| b.* = @intCast(i + 1);
    pre_tag = libTag();
    pre_sum = libSum(&bytes, bytes.len);
    pre_selected = libSelected();
}

pub fn main() !void {
    var bytes: [100]u8 = undefined;
    for (&bytes, 0..) |*b, i| b.* = @intCast(i + 1);
    const expected = 100 * 101 / 2;
    const tag = libTag();
    const selected = libSelected();
    const sum = libSum(&bytes, bytes.len);
    print(
        "pre_tag={d} pre_selected={} pre_sum={d} post_tag={d} selected={} sum={d}\n",
        .{ pre_tag, pre_selected, pre_sum, tag, selected, sum },
    );
    if (comptime builtin.target.ofmt == .elf) {
        if (pre_tag != 1 or pre_selected or pre_sum != expected) return error.WrongFallback;
    }
    if (!selected or sum != expected) return error.WrongInstall;
    if (tag == 1) return error.WrongLevel;
}
