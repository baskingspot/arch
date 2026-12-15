//! The comptime half that runs inside a variant object. It exports a kernel
//! module's C-ABI functions under level-suffixed hidden names and checks a
//! type-only manifest against the kernel.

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

pub fn exportNamed(
    comptime Module: type,
    comptime prefix: []const u8,
    comptime level: []const u8,
    comptime names: []const []const u8,
) void {
    inline for (names) |name| {
        if (!@hasDecl(Module, name)) {
            @compileError("arch: the kernel has no pub fn " ++ name);
        }
        const f = @field(Module, name);
        if (!isCFunc(@TypeOf(f))) {
            @compileError("arch: " ++ name ++ " must be callconv(.c)");
        }
        @export(&f, .{
            .name = prefix ++ "_" ++ level ++ "_" ++ name,
            .visibility = .hidden,
        });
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
        if (!isCFunc(@TypeOf(f))) {
            @compileError("arch: " ++ name ++ " must be callconv(.c)");
        }
        const manifest = @field(Api, name);
        const ptr_info = switch (@typeInfo(manifest)) {
            .pointer => |p| p,
            else => @compileError("arch: api." ++ name ++ " must be a function pointer type"),
        };
        if (ptr_info.size != .one or ptr_info.child != @TypeOf(f)) {
            @compileError("arch: api." ++ name ++ " does not match the kernel's function");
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
