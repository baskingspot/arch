const std = @import("std");
const print = std.debug.print;
const Io = std.Io;

const fast = @import("fast");

const Op = *const fn (u64) callconv(.c) u64;
const iterations: u64 = 20_000_000;

noinline fn direct(x: u64) callconv(.c) u64 {
    return x +% 1;
}

fn measureDirect(io: Io, n: u64) i96 {
    const start: Io.Clock.Timestamp = .now(io, .awake);
    var acc: u64 = 0;
    var i: u64 = 0;
    while (i < n) : (i += 1) acc +%= direct(i);
    std.mem.doNotOptimizeAway(acc);
    return start.untilNow(io).raw.nanoseconds;
}

noinline fn measurePlain(io: Io, op: Op, n: u64) i96 {
    const start: Io.Clock.Timestamp = .now(io, .awake);
    var acc: u64 = 0;
    var i: u64 = 0;
    while (i < n) : (i += 1) acc +%= op(i);
    std.mem.doNotOptimizeAway(acc);
    return start.untilNow(io).raw.nanoseconds;
}

fn measureGenerated(io: Io, n: u64) i96 {
    const start: Io.Clock.Timestamp = .now(io, .awake);
    var acc: u64 = 0;
    var i: u64 = 0;
    while (i < n) : (i += 1) acc +%= fast.addOne(i);
    std.mem.doNotOptimizeAway(acc);
    return start.untilNow(io).raw.nanoseconds;
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    _ = measureDirect(io, 1_000_000);
    _ = measurePlain(io, &direct, 1_000_000);
    _ = measureGenerated(io, 1_000_000);

    const direct_ns = measureDirect(io, iterations);
    const plain_ns = measurePlain(io, &direct, iterations);
    const generated_ns = measureGenerated(io, iterations);

    print(
        "iterations={d} direct={d:.3}ns plain={d:.3}ns generated={d:.3}ns\n",
        .{
            iterations,
            @as(f64, @floatFromInt(direct_ns)) / @as(f64, @floatFromInt(iterations)),
            @as(f64, @floatFromInt(plain_ns)) / @as(f64, @floatFromInt(iterations)),
            @as(f64, @floatFromInt(generated_ns)) / @as(f64, @floatFromInt(iterations)),
        },
    );
}
