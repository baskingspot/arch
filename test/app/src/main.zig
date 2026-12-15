const std = @import("std");
const print = std.debug.print;

const fast = @import("fast");

pub fn main(init: std.process.Init) !void {
    _ = init;

    var bytes: [100]u8 = undefined;
    for (&bytes, 0..) |*byte, i| byte.* = @intCast(i + 1);
    const expected = 100 * 101 / 2;

    const got = fast.sum(&bytes, bytes.len);
    const level_name = if (fast.selected_level) |lvl| lvl.id else "none";

    print(
        "selected={s} sum={d} expected={d}\n",
        .{ level_name, got, expected },
    );
    if (got != expected) return error.WrongSum;
}
