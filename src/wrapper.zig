//! One variant object's root. build.zig imports the kernel as `source` and
//! passes the prefix, level, and optional manifest through `variant_options`.

const std = @import("std");

const arch = @import("arch");
const arch_internal = @import("arch_internal");
const source = @import("source");
const options = @import("variant_options");

// A safety panic in a variant object forwards to the main module's handler
// instead of linking std's stack-trace and DWARF machinery into every object.
pub const panic = std.debug.FullPanic(forwardPanic);

fn forwardPanic(msg: []const u8, ret_addr: ?usize) noreturn {
    const PanicFn = fn ([*]const u8, usize, usize) callconv(.c) noreturn;
    const main = @extern(*const PanicFn, .{
        .name = options.prefix ++ "_panic",
        .visibility = .hidden,
    });
    main(msg.ptr, msg.len, ret_addr orelse @returnAddress());
}

comptime {
    if (options.check_manifest) {
        const api = @import("api");
        arch_internal.verify(source, api, options.names);
        exportNamed(source, options.names);
    } else {
        arch_internal.exportAll(source, options.prefix, options.level);
    }
}

fn exportNamed(comptime Module: type, comptime names: []const []const u8) void {
    inline for (names) |name| {
        const f = @field(Module, name);
        if (isCFunc(@TypeOf(f))) {
            @export(&f, .{
                .name = options.prefix ++ "_" ++ options.level ++ "_" ++ name,
                .visibility = .hidden,
            });
        } else {
            arch.word.exportEntry(f, options.prefix, options.level, name);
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
