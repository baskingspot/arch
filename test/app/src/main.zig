const std = @import("std");
const print = std.debug.print;

const fast = @import("fast");
const fast2 = @import("fast2");
const fast3 = @import("fast3");

pub fn main(init: std.process.Init) !void {
    _ = init;

    var bytes: [100]u8 = undefined;
    for (&bytes, 0..) |*byte, i| byte.* = @intCast(i + 1);
    const expected = 100 * 101 / 2;

    const got = fast.sum(&bytes, bytes.len);
    const tag = fast.tag();
    const got2 = fast2.sum(&bytes, bytes.len);
    const tag2 = fast2.tag();
    const before_tag = fast3.tag();
    const before_sum = fast3.sum(&bytes, bytes.len);
    const before_level_null = fast3.selected_level == null;
    fast3.init();
    const after_tag = fast3.tag();
    const after_sum = fast3.sum(&bytes, bytes.len);
    const level_name = if (fast.selected_level) |lvl| lvl.id else "none";
    const dispatched = fast.dispatched;

    print(
        "selected={s} tag={d} sum={d} expected={d} second_tag={d} second_sum={d} " ++
            "before_tag={d} before_sum={d} before_null={} after_tag={d} after_sum={d} " ++
            "dispatched={}\n",
        .{
            level_name, tag,        got,               expected,  tag2,      got2,
            before_tag, before_sum, before_level_null, after_tag, after_sum, dispatched,
        },
    );
    if (got != expected or got2 != expected) return error.WrongSum;
    if (before_sum != expected or after_sum != expected) return error.WrongSum;
    if (!before_level_null) return error.WrongFallback;
    if (after_tag != tag) return error.WrongInstall;
    if (dispatched and before_tag != 1 and before_tag != tag) return error.WrongFallback;
}
