const std = @import("std");
const print = std.debug.print;

const fast = @import("fast");

pub fn main(init: std.process.Init) !void {
    _ = init;

    var bytes: [100]u8 = undefined;
    for (&bytes, 0..) |*byte, i| byte.* = @intCast(i + 1);
    const expected = 100 * 101 / 2;

    const got = fast.sum(&bytes, bytes.len);

    print(
        "selected={s} sum={d} expected={d}\n",
        .{ @tagName(fast.selected_level orelse .baseline), got, expected },
    );
    if (got != expected) return error.WrongSum;
}
