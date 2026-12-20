/// The result of a word-ABI kernel: two scalar fields that cross in two
/// machine words.
pub const Summary = struct {
    tier: u32,
    total: u64,
};
