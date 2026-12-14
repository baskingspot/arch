//! One variant object's root. build.zig imports the kernel as `source` and
//! passes the prefix and level through `variant_options`.

const arch = @import("arch_internal");
const source = @import("source");
const options = @import("variant_options");

comptime {
    arch.exportAll(source, options.prefix, options.level);
}
