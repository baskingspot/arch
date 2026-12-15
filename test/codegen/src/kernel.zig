const builtin = @import("builtin");

pub fn probe(input: [*]const u8, out: [*]u8, len: usize) callconv(.c) void {
    if (comptime builtin.cpu.arch == .x86_64) {
        const Width = if (comptime builtin.cpu.has(.x86, .avx512bw))
            64
        else if (comptime builtin.cpu.has(.x86, .avx2))
            32
        else
            16;
        var sum: u32 = 0;
        var i: usize = 0;
        while (i + Width <= len) : (i += Width) {
            const v: @Vector(Width, u8) = input[i..][0..Width].*;
            const w: @Vector(Width, u16) = @intCast(v);
            sum +%= @reduce(.Add, w);
        }
        out[0] = @truncate(sum);
    } else if (comptime builtin.cpu.arch == .aarch64) {
        if (comptime builtin.cpu.has(.aarch64, .aes)) {
            asm volatile ("aese v0.16b, v1.16b\n\taesmc v0.16b, v0.16b" ::: .{ .memory = true });
        }
        if (comptime builtin.cpu.has(.aarch64, .sve)) {
            asm volatile ("ptrue p0.b, all\n\tadd z0.b, z0.b, z1.b" ::: .{ .memory = true });
        }
        out[0] = input[0];
    } else {
        out[0] = input[0];
    }
}
