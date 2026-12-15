pub fn sum(bytes: [*]const u8, len: usize) callconv(.c) u64 {
    var total: u64 = 0;
    for (bytes[0..len]) |b| total += b;
    return total;
}
