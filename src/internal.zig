//! The comptime half that checks a type-only manifest against a kernel, and
//! exports C-ABI functions under level-suffixed hidden names.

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

pub fn verify(
    comptime Module: type,
    comptime Api: type,
    comptime names: []const []const u8,
) void {
    inline for (names) |name| {
        if (!@hasDecl(Module, name)) {
            @compileError("arch: the kernel has no pub fn " ++ name);
        }
        if (!@hasDecl(Api, name)) {
            @compileError("arch: the manifest has no declaration " ++ name);
        }
        const f = @field(Module, name);
        const manifest = @field(Api, name);
        if (isCFunc(@TypeOf(f))) {
            const ptr_info = switch (@typeInfo(manifest)) {
                .pointer => |p| p,
                else => @compileError("arch: api." ++ name ++ " must be a function pointer type"),
            };
            if (ptr_info.size != .one or ptr_info.child != @TypeOf(f)) {
                @compileError("arch: api." ++ name ++ " does not match the kernel's function");
            }
        } else {
            if (FuncType(manifest) != @TypeOf(f)) {
                @compileError("arch: api." ++ name ++ " does not match the kernel's function");
            }
        }
    }
}

fn FuncType(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .@"fn" => T,
        .pointer => |p| switch (@typeInfo(p.child)) {
            .@"fn" => p.child,
            else => @compileError("arch: api entry is not a function type"),
        },
        else => @compileError("arch: api entry is not a function type"),
    };
}

fn isCFunc(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"fn" => |f| std.meta.activeTag(f.attrs.@"callconv") ==
            std.meta.activeTag(std.lang.CallingConvention.c),
        else => false,
    };
}
