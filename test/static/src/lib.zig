const fast = @import("fast");

pub export fn libSum(bytes: [*]const u8, len: usize) callconv(.c) u64 {
    return fast.sum(bytes, len);
}

pub export fn libTag() callconv(.c) u32 {
    return fast.tag();
}

pub export fn libSelected() callconv(.c) bool {
    return fast.selected_level != null;
}
