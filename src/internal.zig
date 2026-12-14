//! The comptime half that runs inside a variant object. It exports every
//! `pub callconv(.c)` function of the kernel module under a level name.

const std = @import("std");

pub fn exportAll(
    comptime Module: type,
    comptime prefix: []const u8,
    comptime level: []const u8,
) void {
    for (@typeInfo(Module).@"struct".decl_names) |decl_name| {
        const f = @field(Module, decl_name);
        if (isCFunc(@TypeOf(f))) {
            @export(&f, .{
                .name = prefix ++ "_" ++ level ++ "_" ++ decl_name,
                .visibility = .hidden,
            });
        }
    }
}

fn isCFunc(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"fn" => |f| std.meta.activeTag(f.attrs.@"callconv") ==
            std.meta.activeTag(std.lang.CallingConvention.c),
        else => false,
    };
}
