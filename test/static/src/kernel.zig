const builtin = @import("builtin");

pub fn sum(bytes: [*]const u8, len: usize) callconv(.c) u64 {
    var total: u64 = 0;
    var i: usize = 0;
    while (i < len) : (i += 1) total += bytes[i];
    return total;
}
pub fn tag() callconv(.c) u32 {
    if (comptime builtin.cpu.arch == .x86_64) {
        if (builtin.cpu.has(.x86, .avx2)) return 3;
        if (builtin.cpu.has(.x86, .sse4_2)) return 2;
        return 1;
    }
    if (builtin.cpu.has(.aarch64, .sve2)) return 4;
    if (builtin.cpu.has(.aarch64, .sve)) return 3;
    if (builtin.cpu.has(.aarch64, .aes)) return 2;
    return 1;
}
