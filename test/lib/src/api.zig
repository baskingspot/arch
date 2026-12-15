/// The type-only manifest the generated module and the kernel share.
pub const sum = *const fn ([*]const u8, usize) callconv(.c) u64;
pub const tag = *const fn () callconv(.c) u32;
