//! Internal one-time initialization with an atomic fast path.
//!
//! This file is not re-exported by `root.zig`; `Cached` is not part of the
//! package API. The first caller runs `init`; concurrent callers wait for it
//! and read the published value. The fast path is one acquire load. No
//! allocator and no blocking primitive: the wait is a spin loop, so an
//! initializer that never returns would deadlock, and it must not allocate
//! or call `memcpy`, `memset`, or `memmove`. A recursive or registering
//! initializer is not supported.

const std = @import("std");
const atomic = std.atomic;
const testing = std.testing;

/// Internal to the detectors; do not expose this type outside the package.
/// The initializer contract is described at the top of this file.
pub fn Cached(comptime T: type, comptime init: fn () T) type {
    return struct {
        const Self = @This();
        const State = enum(u8) { uninit, initializing, ready };

        var state: atomic.Value(State) = .init(.uninit);
        var value: T = undefined;

        /// The value, initialized on the first call. Thread safe.
        pub fn get() *const T {
            @disableIntrinsics();
            if (state.load(.acquire) == .ready) return &value;
            return getSlow();
        }

        noinline fn getSlow() *const T {
            @branchHint(.cold);
            @disableIntrinsics();
            while (true) {
                if (state.cmpxchgStrong(.uninit, .initializing, .acquire, .acquire)) |observed| {
                    switch (observed) {
                        .ready => return &value,
                        .initializing => {
                            while (state.load(.acquire) != .ready) atomic.spinLoopHint();
                            return &value;
                        },
                        .uninit => unreachable,
                    }
                }
                value = init();
                state.store(.ready, .release);
                return &value;
            }
        }

        pub fn isInitialized() bool {
            return state.load(.acquire) == .ready;
        }
    };
}

test "Cached runs the initializer once under contention" {
    const Counter = struct {
        var calls: atomic.Value(u32) = .init(0);
        fn init() u32 {
            var i: u32 = 0;
            while (i < 100_000) : (i += 1) atomic.spinLoopHint();
            return calls.fetchAdd(1, .monotonic) + 1;
        }
    };
    const Cell = Cached(u32, Counter.init);
    Counter.calls.store(0, .monotonic);

    const Worker = struct {
        fn run(result: **const u32) void {
            result.* = Cell.get();
        }
    };
    var results: [4]*const u32 = undefined;
    var threads: [4]std.Thread = undefined;
    for (&threads, 0..) |*thread, i| {
        thread.* = try std.Thread.spawn(.{}, Worker.run, .{&results[i]});
    }
    for (threads) |thread| thread.join();

    try testing.expectEqual(@as(u32, 1), Counter.calls.load(.monotonic));
    for (results) |r| {
        try testing.expectEqual(r, Cell.get());
        try testing.expectEqual(@as(u32, 1), r.*);
    }
    try testing.expect(Cell.isInitialized());
}
