/// The length is `u32` while the kernel takes `usize`; the build must reject
/// this manifest instead of linking a mismatched ABI.
pub const sum = *const fn ([*]const u8, u32) callconv(.c) u64;
