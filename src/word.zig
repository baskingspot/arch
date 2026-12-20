//! The word ABI for Zig-signature kernels. A kernel keeps its normal Zig
//! signature; the variant object exports a C-ABI entry that packs arguments
//! into at most six machine words, calls the kernel, and returns a result in
//! registers. The generated module calls that entry and unpacks the result.
//!
//! Arguments are slices, pointers, integers, enums, bools, packed structs, and
//! structs of those whose fields fit in one word, which travel as words, and
//! other types, which travel by pointer, up to six words in all. Results are
//! `void`, a word, a struct of up to two word fields, or a struct of an enum
//! of a byte and two `usize` that are equal when the enum is its first value
//! (`ConvertResult`), which crosses in two words on a 64-bit target.

const std = @import("std");
const assert = std.debug.assert;

const level_mod = @import("level.zig");

/// The most words an entry takes.
pub const max_words = 6;

/// The function type of a manifest entry: a function type or a pointer to
/// one.
pub fn Func(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .@"fn" => T,
        .pointer => |p| switch (@typeInfo(p.child)) {
            .@"fn" => p.child,
            else => @compileError("arch: word manifest entry is not a function"),
        },
        else => @compileError("arch: word manifest entry is not a function"),
    };
}

/// The return type of the function in `T`.
pub fn Return(comptime T: type) type {
    return @typeInfo(Func(T)).@"fn".return_type.?;
}

/// Parameter `i` of the function in `T`.
pub fn Param(comptime T: type, comptime i: usize) type {
    return @typeInfo(Func(T)).@"fn".param_types[i].?;
}

/// The entry a variant object exports for the function in `T`.
pub fn EntryFn(comptime T: type) type {
    return fn (usize, usize, usize, usize, usize, usize) callconv(.c) Packed(Return(T));
}

/// The dispatch table entry for one word-ABI function. The generated module
/// declares one slot per manifest name, typed by the manifest function.
pub fn Slot(comptime T: type) type {
    const F = Func(T);
    const R = Return(T);
    return struct {
        const Self = @This();
        entry: *const EntryFn(T),

        /// Calls the installed entry with `args` packed into words and
        /// returns its result unpacked.
        pub inline fn call(self: *const Self, args: std.meta.ArgsTuple(F)) R {
            var w: [max_words]usize = undefined;
            comptime var i = 0;
            inline for (comptime @typeInfo(F).@"fn".param_types, 0..) |p, k| {
                i += toWords(p.?, &args[k], w[i..]);
            }
            comptime assert(i <= max_words);
            const entry = @atomicLoad(*const EntryFn(T), &self.entry, .monotonic);
            return fromWordsAs(R, tight, entry(w[0], w[1], w[2], w[3], w[4], w[5]));
        }
    };
}

/// Points `slot` at the entry `build.zig` exported for `name` in `chosen`'s
/// object. The generated module calls it once, from its init entry.
pub fn install(
    comptime T: type,
    slot: *Slot(T),
    comptime levels: anytype,
    comptime prefix: []const u8,
    comptime name: []const u8,
    chosen: anytype,
) void {
    inline for (levels) |level_| {
        if (level_.eql(chosen)) {
            slot.entry = @extern(*const EntryFn(T), .{
                .name = level_mod.symbol(level_.id, prefix, name),
                .visibility = .hidden,
            });
            return;
        }
    }
}

/// Returns the entry `build.zig` exported for `name` in `chosen`'s object.
pub fn resolve(
    comptime T: type,
    comptime levels: anytype,
    comptime prefix: []const u8,
    comptime name: []const u8,
    chosen: anytype,
) *const EntryFn(T) {
    inline for (levels) |level_| {
        if (level_.eql(chosen)) {
            return @extern(*const EntryFn(T), .{
                .name = level_mod.symbol(level_.id, prefix, name),
                .visibility = .hidden,
            });
        }
    }
    @panic("arch.word.resolve: chosen level is not in levels");
}

/// Exports the word-ABI entry for `f` under the level-suffixed hidden symbol
/// `build.zig` expects. Called from a variant object.
pub fn exportEntry(
    comptime f: anytype,
    comptime prefix: []const u8,
    comptime level: []const u8,
    comptime name: []const u8,
) void {
    const E = Entry(f);
    @export(&E.entry, .{
        .name = prefix ++ "_" ++ level ++ "_" ++ name,
        .visibility = .hidden,
    });
}

/// Returns a local C-ABI entry for `f`, which packs and unpacks its result
/// with the same word layout as an exported entry. A caller resolving its own
/// slots uses this for the target's own tier, which has no exported object.
pub fn localEntry(comptime f: anytype) *const EntryFn(@TypeOf(f)) {
    return &Entry(f).entry;
}

fn Entry(comptime f: anytype) type {
    const F = @TypeOf(f);
    return struct {
        fn entry(
            w0: usize,
            w1: usize,
            w2: usize,
            w3: usize,
            w4: usize,
            w5: usize,
        ) callconv(.c) Packed(Return(F)) {
            const args = argsFromWords(F, .{ w0, w1, w2, w3, w4, w5 });
            return toResult(@call(.always_inline, f, args));
        }
    };
}

/// Two words, the first in the low half: on a 64-bit target a `u128`, which
/// comes back in two registers under the C calling convention and which
/// LLVM keeps in registers instead of a stack slot.
const Words = @Int(.unsigned, 2 * @bitSizeOf(usize));

/// Whether a three-field struct crosses in two words. The first field is an
/// enum of a byte and the other two are words; see `checkTight`.
const tight = @bitSizeOf(usize) == 64;

/// What an entry returns for a function returning `R`, with the default
/// `tight` rule: `R` itself where the C calling convention has it, so the
/// call can be a tail call, else words.
pub fn Packed(comptime R: type) type {
    return PackedAs(R, tight);
}

/// What an entry returns for a function returning `R`, choosing whether a
/// three-field struct crosses in the tight two-word form (`tight = true`) or
/// in three words (`tight = false`, for a call that stays in one compilation
/// unit).
pub fn PackedAs(comptime R: type, comptime is_tight: bool) type {
    return RetAs(R, is_tight);
}

fn RetAs(comptime R: type, comptime t: bool) type {
    if (R == void or R == bool or R == usize) return R;
    if (@typeInfo(R) == .@"struct" and @typeInfo(R).@"struct".field_names.len == 3 and !t) {
        return @Int(.unsigned, 3 * @bitSizeOf(usize));
    }
    return Words;
}

inline fn argsFromWords(comptime F: type, w: [max_words]usize) std.meta.ArgsTuple(F) {
    var args: std.meta.ArgsTuple(F) = undefined;
    comptime var i = 0;
    inline for (comptime @typeInfo(F).@"fn".param_types, 0..) |p, k| {
        args[k] = argFromWords(p.?, w[i..]);
        i += comptime wordCount(p.?);
    }
    comptime assert(i <= w.len);
    return args;
}

/// How an argument of type `T` travels: a slice as its pointer and length,
/// a scalar as one word, anything else as a pointer to it.
const Pass = enum { slice, word, ref };

fn pass(comptime T: type) Pass {
    return switch (@typeInfo(T)) {
        .pointer => |p| if (p.size == .slice) .slice else .word,
        .int => |n| if (n.bits <= @bitSizeOf(usize)) .word else .ref,
        .bool, .@"enum" => .word,
        .@"struct" => if (fieldBits(T) <= @bitSizeOf(usize)) .word else .ref,
        else => .ref,
    };
}

/// The bits of a word that hold `T`, a struct, packed as it is or field by
/// field, such as `base64.EncodeOptions`; more than a word where a field is
/// not an integer, enum, or bool. In a word, such options cost no stack
/// store and reload around the call.
fn fieldBits(comptime T: type) usize {
    const s = @typeInfo(T).@"struct";
    if (s.layout == .@"packed") return @bitSizeOf(T);
    var bits: usize = 0;
    const count = comptime s.field_names.len;
    inline for (0..count) |i| bits += switch (@typeInfo(s.field_types[i])) {
        .int, .@"enum", .bool => @bitSizeOf(s.field_types[i]),
        else => @bitSizeOf(usize) + 1,
    };
    return bits;
}

fn wordCount(comptime T: type) usize {
    return if (pass(T) == .slice) 2 else 1;
}

inline fn toWords(comptime T: type, x: *const T, w: []usize) usize {
    switch (comptime pass(T)) {
        .slice => {
            w[0] = @intFromPtr(x.ptr);
            w[1] = x.len;
        },
        .ref => w[0] = @intFromPtr(x),
        .word => w[0] = toWord(x.*),
    }
    return comptime wordCount(T);
}

inline fn argFromWords(comptime T: type, w: []const usize) T {
    return switch (comptime pass(T)) {
        .slice => @as(@TypeOf(@as(T, undefined).ptr), @ptrFromInt(w[0]))[0..w[1]],
        .ref => @as(*const T, @ptrFromInt(w[0])).*,
        .word => fromWord(T, w[0]),
    };
}

inline fn toWord(x: anytype) usize {
    const T = @TypeOf(x);
    const s = switch (@typeInfo(T)) {
        .@"struct" => |s| if (s.layout == .@"packed") return scalarWord(x) else s,
        else => return scalarWord(x),
    };
    var w: usize = 0;
    comptime var at = 0;
    const count = comptime s.field_names.len;
    inline for (0..count) |i| {
        const name = comptime s.field_names[i];
        const field_t = comptime s.field_types[i];
        w |= scalarWord(@field(x, name)) << at;
        at += @bitSizeOf(field_t);
    }
    return w;
}

inline fn scalarWord(x: anytype) usize {
    const T = @TypeOf(x);
    return switch (@typeInfo(T)) {
        .pointer => @intFromPtr(x),
        .bool => @intFromBool(x),
        .@"enum" => @intCast(@backingInt(x)),
        .int => |n| blk: {
            const U = @Int(.unsigned, n.bits);
            break :blk @as(@Int(.unsigned, @bitSizeOf(usize)), @as(U, @bitCast(x)));
        },
        .@"struct" => @as(@Int(.unsigned, @bitSizeOf(T)), @bitCast(x)),
        else => @compileError("arch.word: no word for " ++ @typeName(T)),
    };
}

inline fn fromWord(comptime T: type, w: usize) T {
    const s = switch (@typeInfo(T)) {
        .@"struct" => |s| if (s.layout == .@"packed") return scalarFromWord(T, w) else s,
        else => return scalarFromWord(T, w),
    };
    var x: T = undefined;
    comptime var at = 0;
    const count = comptime s.field_names.len;
    inline for (0..count) |i| {
        const name = comptime s.field_names[i];
        const field_t = comptime s.field_types[i];
        @field(x, name) = scalarFromWord(field_t, w >> at & ((1 << @bitSizeOf(field_t)) - 1));
        at += @bitSizeOf(field_t);
    }
    return x;
}

inline fn scalarFromWord(comptime T: type, w: usize) T {
    return switch (@typeInfo(T)) {
        .pointer => @ptrFromInt(w),
        .bool => w != 0,
        .@"enum" => @fromBackingInt(@intCast(w)),
        .int => |n| @bitCast(@as(@Int(.unsigned, n.bits), @truncate(w))),
        .@"struct" => @bitCast(@as(@Int(.unsigned, @bitSizeOf(T)), @truncate(w))),
        else => @compileError("arch.word: no word for " ++ @typeName(T)),
    };
}

/// Packs `r` into what an entry returns, for a kernel's own out-of-line
/// helpers that return `Packed(R)` to avoid a stack copy.
pub inline fn pack(r: anytype) Packed(@TypeOf(r)) {
    return packAs(tight, r);
}

/// Packs `r` with an explicit `tight` choice; see `PackedAs`.
pub inline fn packAs(comptime is_tight: bool, r: anytype) PackedAs(@TypeOf(r), is_tight) {
    return toResultAs(is_tight, r);
}

/// Unpacks a value an out-of-line helper returned in `Packed(R)` form.
pub inline fn unpack(comptime R: type, w: Packed(R)) R {
    return unpackAs(R, tight, w);
}

/// Unpacks a value with an explicit `tight` choice; see `PackedAs`.
pub inline fn unpackAs(comptime R: type, comptime is_tight: bool, w: PackedAs(R, is_tight)) R {
    return fromWordsAs(R, is_tight, w);
}

inline fn toResult(r: anytype) Packed(@TypeOf(r)) {
    return toResultAs(tight, r);
}

inline fn fromWords(comptime R: type, w: Packed(R)) R {
    return fromWordsAs(R, tight, w);
}

inline fn toResultAs(comptime t: bool, r: anytype) RetAs(@TypeOf(r), t) {
    const R = @TypeOf(r);
    const W = RetAs(R, t);
    if (W == R) return r;
    return switch (@typeInfo(R)) {
        .@"struct" => |s| blk: {
            const count = comptime s.field_names.len;
            if (count > 3) @compileError("arch.word: more than three fields in " ++ @typeName(R));
            if (count == 3 and @bitSizeOf(W) < 3 * @bitSizeOf(usize)) {
                comptime checkTight(s);
                const tag = toWord(@field(r, s.field_names[0]));
                const first = @field(r, s.field_names[1]);
                const second = @field(r, s.field_names[2]);
                const high = @as(W, first) << @bitSizeOf(usize);
                // The first enum value (`none`) says the two words are
                // equal: the low word is zero, as a two-field result's tag
                // is, with no shifts on the path every success takes.
                if (tag == 0) {
                    assert(second == first);
                    break :blk high;
                }
                assert(second >> (@bitSizeOf(usize) - 8) == 0);
                break :blk @as(W, tag | second << 8) | high;
            }
            var w: W = 0;
            inline for (0..count) |k| {
                const name = comptime s.field_names[k];
                w |= @as(W, toWord(@field(r, name))) << (@bitSizeOf(usize) * k);
            }
            break :blk w;
        },
        else => toWord(r),
    };
}

inline fn fromWordsAs(comptime R: type, comptime t: bool, w: RetAs(R, t)) R {
    const W = RetAs(R, t);
    if (W == R) return w;
    return switch (@typeInfo(R)) {
        .@"struct" => |s| blk: {
            var r: R = undefined;
            const count = comptime s.field_names.len;
            if (count == 3 and @bitSizeOf(W) < 3 * @bitSizeOf(usize)) {
                comptime checkTight(s);
                const low: usize = @truncate(w);
                const first: usize = @truncate(w >> @bitSizeOf(usize));
                @field(r, s.field_names[0]) = fromWord(s.field_types[0], low & 0xFF);
                @field(r, s.field_names[1]) = first;
                @field(r, s.field_names[2]) = if (low & 0xFF == 0) first else low >> 8;
                break :blk r;
            }
            inline for (0..count) |k| {
                const name = comptime s.field_names[k];
                const field_t = comptime s.field_types[k];
                @field(r, name) = fromWord(field_t, @truncate(w >> (@bitSizeOf(usize) * k)));
            }
            break :blk r;
        },
        else => fromWord(R, @truncate(w)),
    };
}

/// A struct that crosses in two words with three fields: an enum of a byte,
/// then two words that are equal where the enum is its first value, on a
/// 64-bit target (`tight`).
fn checkTight(comptime s: std.lang.Type.Struct) void {
    const ok = @bitSizeOf(usize) == 64 and
        @typeInfo(s.field_types[0]) == .@"enum" and @bitSizeOf(s.field_types[0]) <= 8 and
        s.field_types[1] == usize and s.field_types[2] == usize;
    if (!ok) @compileError(
        "arch.word: three fields cross only as an enum of a byte and two usize, on 64-bit targets",
    );
}

test "arguments and results cross as words unchanged" {
    const testing = std.testing;
    const Opts = struct { a: u8, b: bool };
    const P = packed struct(u8) { x: u3, y: u5 };
    const E = enum(u8) { one = 1, two = 2 };
    const s: []const u16 = &.{ 1, 2, 3 };
    var w: [max_words]usize = undefined;
    var i: usize = 0;
    const o: Opts = .{ .a = 9, .b = true };
    const p: P = .{ .x = 5, .y = 17 };
    const n: i32 = -4;
    i += toWords([]const u16, &s, w[i..]);
    i += toWords(Opts, &o, w[i..]);
    i += toWords(P, &p, w[i..]);
    i += toWords(i32, &n, w[i..]);
    try testing.expectEqual(5, i);
    try testing.expectEqualSlices(u16, s, argFromWords([]const u16, w[0..]));
    try testing.expectEqual(o, argFromWords(Opts, w[2..]));
    try testing.expectEqual(p, argFromWords(P, w[3..]));
    try testing.expectEqual(n, argFromWords(i32, w[4..]));
    const Two = struct { err: u8, count: usize };
    const r: Two = .{ .err = 1, .count = 42 };
    try testing.expectEqual(r, fromWords(Two, toResult(r)));
    try testing.expectEqual(E.two, fromWords(E, toResult(E.two)));
    try testing.expectEqual(true, fromWords(bool, toResult(true)));
    const Tag = enum(u8) { ok, bad };
    const Three = struct { err: Tag, count: usize, written: usize };
    const big = std.math.maxInt(usize);
    const bad: Three = .{ .err = .bad, .count = big, .written = 123 };
    try testing.expectEqual(bad, unpack(Three, pack(bad)));
    const good: Three = .{ .err = .ok, .count = big, .written = big };
    try testing.expectEqual(good, unpack(Three, pack(good)));
    if (comptime @bitSizeOf(usize) == 64) {
        const top: Three = .{ .err = .bad, .count = big, .written = (1 << 56) - 1 };
        try testing.expectEqual(top, unpack(Three, pack(top)));
        try testing.expectEqual(2 * @bitSizeOf(usize), @bitSizeOf(Packed(Three)));
    }
    try testing.expectEqual(bad, unpackAs(Three, false, packAs(false, bad)));
    try testing.expectEqual(good, unpackAs(Three, false, packAs(false, good)));
    try testing.expectEqual(3 * @bitSizeOf(usize), @bitSizeOf(PackedAs(Three, false)));
}

test "localEntry and Slot call a slice-taking kernel" {
    const testing = std.testing;
    const Two = struct { err: u8, count: usize };
    const Kernels = struct {
        fn sum(bytes: []const u8) Two {
            var total: usize = 0;
            for (bytes) |b| total += b;
            return .{ .err = 0, .count = total };
        }
    };
    // The entry packs and unpacks the slice and struct result; the slot
    // calls it with the plain Zig signature.
    var slot: Slot(@TypeOf(Kernels.sum)) = .{ .entry = localEntry(Kernels.sum) };
    const got = slot.call(.{&.{ 1, 2, 3 }});
    try testing.expectEqual(Two{ .err = 0, .count = 6 }, got);
}
