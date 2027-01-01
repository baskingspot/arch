const std = @import("std");
const Build = std.Build;
const panic = std.debug.panic;
const Io = std.Io;
const mem = std.mem;
const Target = std.Target;
const zig = std.zig;

const aarch64_mod = @import("src/aarch64.zig");
const level = @import("src/level.zig");

pub const aarch64 = aarch64_mod;
pub const aarch64_levels = aarch64_mod.levels;

/// How `addResolved` chooses between the runtime table and compiling the
/// source for the target CPU.
pub const Dispatch = enum {
    /// Use the target-class rule, but compile directly when the target
    /// guarantees the first level.
    auto,
    /// Always build the runtime table.
    runtime,
    /// Always compile the source for the target CPU.
    native,
};

/// The target-class rule for `.auto`: runtime on generic or baseline
/// x86-64/aarch64, direct on native or named CPUs. `addResolved` also compiles
/// directly when the target guarantees the first level.
pub fn dispatchByDefault(target: Build.ResolvedTarget) bool {
    if (target.query.isNativeCpu()) return false;
    const cpu = target.result.cpu;
    return switch (cpu.arch) {
        .x86_64 => cpu.model == Target.Cpu.Model.baseline(cpu.arch, target.result.os) or
            mem.startsWith(u8, cpu.model.name, "x86_64"),
        .aarch64 => cpu.model == Target.Cpu.Model.baseline(cpu.arch, target.result.os) or
            mem.eql(u8, cpu.model.name, "generic"),
        else => false,
    };
}
pub const x86_64 = level.x86_64;
pub const Level = level.x86_64.Level;
pub const x86_64_levels = level.x86_64.levels;

pub fn build(b: *Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    _ = b.addModule("arch", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    _ = b.addModule("arch_internal", .{
        .root_source_file = b.path("src/internal.zig"),
        .target = target,
        .optimize = optimize,
    });

    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    const run_tests = b.addRunArtifact(tests);
    b.step("test", "Run the arch tests").dependOn(&run_tests.step);
    b.step("check", "Compile the arch tests without running them").dependOn(&tests.step);
}

fn LevelOf(comptime LevelsT: type) type {
    return switch (@typeInfo(LevelsT)) {
        .pointer => |p| switch (@typeInfo(p.child)) {
            .array => |a| a.child,
            else => p.child,
        },
        .array => |a| a.child,
        else => @compileError("arch: levels must be an array or slice"),
    };
}

fn FeatureType(comptime LevelT: type) type {
    return std.meta.Elem(@TypeOf(@as(LevelT, undefined).add));
}

fn isSymbolFragment(text: []const u8) bool {
    if (text.len == 0) return false;
    for (text) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '_' or c == '-')) return false;
    }
    return true;
}

fn validatePrefix(prefix: []const u8) void {
    if (!zig.isValidId(prefix)) {
        panic("arch: prefix {q} is not a Zig identifier", .{prefix});
    }
}

fn validateNames(names: []const []const u8) void {
    if (names.len == 0) {
        panic("arch: names must not be empty", .{});
    }
    for (names, 0..) |name, i| {
        if (!zig.isValidId(name)) {
            panic("arch: {q} is not a Zig identifier", .{name});
        }
        for (names[0..i]) |prev| {
            if (mem.eql(u8, prev, name)) {
                panic("arch: duplicate name {q}", .{name});
            }
        }
    }
}

const EntryKind = enum { c, word };

const Entry = struct {
    name: []const u8,
    kind: EntryKind,
    arity: usize = 0,
};

fn lazyPathString(b: *Build, path: Build.LazyPath) []const u8 {
    return switch (path) {
        .src_path => |sp| sp.owner.root.joinString(b.allocator, sp.sub_path) catch @panic("OOM"),
        .cwd_relative => |p| p,
        .dependency => |dep| dep.dependency.builder.root.joinString(b.allocator, dep.sub_path) catch
            @panic("OOM"),
        .relative => |r| switch (r.base) {
            .cwd => r.sub_path,
            .build_root => b.root.joinString(b.allocator, r.sub_path) catch @panic("OOM"),
            else => panic("arch: api manifest path base {t} is not supported", .{r.base}),
        },
        .generated => panic("arch: api manifest must be a source file", .{}),
    };
}

fn readFile(b: *Build, path: Build.LazyPath) [:0]const u8 {
    b.dependOnFileContents(path);
    const name = lazyPathString(b, path);
    const io = b.graph.io;
    var file = Io.Dir.cwd().openFile(io, name, .{}) catch |err|
        panic("arch: cannot open {s}: {t}", .{ name, err });
    defer file.close(io);
    var buf: [4096]u8 = undefined;
    var fr = file.reader(io, &buf);
    return fr.interface.allocRemainingAlignedSentinel(
        b.allocator,
        .limited(1 << 20),
        .of(u8),
        0,
    ) catch |err| panic("arch: cannot read {s}: {t}", .{ name, err });
}

fn parseEntries(b: *Build, api: Build.LazyPath, names: []const []const u8) []const Entry {
    const source = readFile(b, api);
    var tree = zig.Ast.parse(b.allocator, source, .{}) catch @panic("OOM");
    defer tree.deinit(b.allocator);
    if (tree.errors.len != 0) {
        panic("arch: api manifest has a syntax error", .{});
    }
    const entries = b.allocator.alloc(Entry, names.len) catch @panic("OOM");
    for (names, 0..) |name, i| {
        entries[i] = parseEntry(&tree, name);
    }
    return entries;
}

fn parseEntry(tree: *const zig.Ast, name: []const u8) Entry {
    var init: ?zig.Ast.Node.Index = null;
    for (tree.rootDecls()) |decl| {
        const vd = tree.fullVarDecl(decl) orelse continue;
        const tok = tree.nodeMainToken(decl) + 1;
        if (mem.eql(u8, tree.tokenSlice(tok), name)) {
            init = vd.ast.init_node.unwrap();
            break;
        }
    }
    const node_init = init orelse
        panic("arch: api manifest has no declaration {s}", .{name});
    var node = node_init;
    while (tree.fullPtrType(node)) |ptr| node = ptr.ast.child_type;
    var buf: [1]zig.Ast.Node.Index = undefined;
    const fp = tree.fullFnProto(&buf, node) orelse
        panic("arch: api.{s} must be a function type", .{name});
    const callconv_c = if (fp.ast.callconv_expr.unwrap()) |cc| blk: {
        break :blk mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(cc)), "c");
    } else false;
    if (!callconv_c and fp.ast.params.len > 6) {
        panic("arch: api.{s} takes more than six parameters", .{name});
    }
    return .{ .name = name, .kind = if (callconv_c) .c else .word, .arity = fp.ast.params.len };
}

fn isStdModel(comptime is_x86: bool, model: *const Target.Cpu.Model) bool {
    if (is_x86) {
        inline for (@typeInfo(Target.x86.cpu).@"struct".decl_names) |name| {
            if (model == &@field(Target.x86.cpu, name)) return true;
        }
    } else {
        inline for (@typeInfo(Target.aarch64.cpu).@"struct".decl_names) |name| {
            if (model == &@field(Target.aarch64.cpu, name)) return true;
        }
    }
    return false;
}

fn featureSetFor(comptime FeatureT: type, features: []const FeatureT) Target.Cpu.Feature.Set {
    var set = Target.Cpu.Feature.Set.empty;
    if (FeatureT == Target.x86.Feature) {
        for (features) |f| set.addFeature(@intCast(@backingInt(f)));
        set.populateDependencies(Target.Cpu.Arch.x86_64.allFeaturesList());
    } else if (FeatureT == aarch64_mod.Feature) {
        for (features) |f| {
            const tf = aarch64_mod.targetFeature(f) orelse panic(
                "arch: aarch64 feature {s} has no LLVM target feature",
                .{@tagName(f)},
            );
            set.addFeature(@intCast(@backingInt(tf)));
        }
        set.populateDependencies(Target.Cpu.Arch.aarch64.allFeaturesList());
    } else {
        @compileError("arch: unsupported feature type");
    }
    return set;
}

fn targetFeatureSet(
    comptime FeatureT: type,
    target: Build.ResolvedTarget,
) Target.Cpu.Feature.Set {
    var set = target.result.cpu.features;
    const arch: Target.Cpu.Arch = if (FeatureT == Target.x86.Feature) .x86_64 else .aarch64;
    set.populateDependencies(arch.allFeaturesList());
    return set;
}

/// Whether the target proves that a level is safe without runtime detection.
fn targetGuarantees(
    comptime LevelT: type,
    lvl: LevelT,
    target: Build.ResolvedTarget,
) bool {
    if (@hasField(LevelT, "min_sve_bytes")) {
        // A target feature set does not carry the host's SVE vector length.
        if (lvl.min_sve_bytes != 0) return false;
    }
    const FeatureT = FeatureType(LevelT);
    const have = targetFeatureSet(FeatureT, target);
    const need = featureSetFor(FeatureT, lvl.need);
    return have.isSuperSetOf(need);
}

/// Levels best first; drop levels below the highest fallback with no
/// runtime-only gate whose `need` features the target CPU satisfies.
fn dispatchLevels(
    comptime LevelT: type,
    levels: []const LevelT,
    target: Build.ResolvedTarget,
) []const LevelT {
    for (levels, 0..) |lvl, i| {
        if (targetGuarantees(LevelT, lvl, target)) return levels[0 .. i + 1];
    }
    return levels;
}

fn validateLevels(comptime LevelT: type, levels: []const LevelT) void {
    const FeatureT = FeatureType(LevelT);
    const is_x86 = FeatureT == Target.x86.Feature;
    const arch = if (is_x86) Target.Cpu.Arch.x86_64 else Target.Cpu.Arch.aarch64;
    const cpu_path = if (is_x86) "std.Target.x86.cpu" else "std.Target.aarch64.cpu";
    if (levels.len == 0) {
        panic("arch: levels must not be empty", .{});
    }
    for (levels, 0..) |lvl, i| {
        if (!isSymbolFragment(lvl.id)) {
            panic("arch: level id {s} is not letters, digits, '_' or '-'", .{lvl.id});
        }
        if (!isStdModel(is_x86, lvl.model)) {
            panic("arch: level {s} uses a CPU model not in {s}", .{ lvl.id, cpu_path });
        }
        for (levels[0..i]) |prev| {
            if (mem.eql(u8, prev.id, lvl.id)) {
                panic("arch: duplicate level id {s}", .{lvl.id});
            }
        }
        var available = lvl.model.features;
        available.addFeatureSet(featureSetFor(FeatureT, lvl.add));
        available.populateDependencies(arch.allFeaturesList());
        for (lvl.need) |f| {
            if (is_x86) {
                if (!available.isEnabled(@intCast(@backingInt(f)))) {
                    panic(
                        "arch: level {s} needs {s}, which its model and add do not enable",
                        .{ lvl.id, @tagName(f) },
                    );
                }
            } else {
                const tf = aarch64_mod.targetFeature(f) orelse panic(
                    "arch: aarch64 feature {s} has no LLVM target feature",
                    .{@tagName(f)},
                );
                if (!available.isEnabled(@intCast(@backingInt(tf)))) {
                    panic(
                        "arch: level {s} needs {s}, which its model and add do not enable",
                        .{ lvl.id, @tagName(f) },
                    );
                }
            }
        }
    }
}

fn writeFeatureList(w: *Io.Writer, features: anytype) !void {
    if (features.len == 0) {
        try w.writeAll("&.{}");
        return;
    }
    try w.writeAll("&.{ ");
    for (features) |f| {
        try w.print(".{f}, ", .{zig.fmtId(@tagName(f))});
    }
    try w.writeAll("}");
}

fn writeLevels(w: *Io.Writer, comptime LevelT: type, levels: []const LevelT) !void {
    const FeatureT = FeatureType(LevelT);
    const is_x86 = FeatureT == Target.x86.Feature;
    const arch_name = if (is_x86) "x86_64" else "aarch64";
    const cpu_path = if (is_x86) "std.Target.x86.cpu" else "std.Target.aarch64.cpu";
    try w.print("const levels = [_]arch.{s}.Level{{\n", .{arch_name});
    for (levels) |lvl| {
        try w.writeAll("    .{\n");
        try w.print("        .id = \"{f}\",\n", .{zig.fmtString(lvl.id)});
        try w.print("        .model = &{s}.{f},\n", .{
            cpu_path,
            zig.fmtId(lvl.model.name),
        });
        try w.writeAll("        .add = ");
        try writeFeatureList(w, lvl.add);
        try w.writeAll(",\n        .need = ");
        try writeFeatureList(w, lvl.need);
        if (@hasField(LevelT, "min_sve_bytes")) {
            try w.print(",\n        .min_sve_bytes = {d},\n", .{lvl.min_sve_bytes});
        } else {
            try w.writeAll(",\n");
        }
        try w.writeAll("    },\n");
    }
    try w.writeAll("};\n");
}

fn writeNamesList(w: *Io.Writer, names: []const []const u8) !void {
    try w.writeAll("&[_][]const u8{ ");
    for (names) |name| {
        try w.print("\"{f}\", ", .{zig.fmtString(name)});
    }
    try w.writeAll("}");
}

fn generateArch(
    b: *Build,
    comptime LevelT: type,
    levels: []const LevelT,
    entries: []const Entry,
    prefix: []const u8,
    section: []const u8,
    auto_init: bool,
) []const u8 {
    const FeatureT = FeatureType(LevelT);
    const is_x86 = FeatureT == Target.x86.Feature;
    const arch_name = if (is_x86) "x86_64" else "aarch64";
    const detect = if (is_x86) "arch.x86_64.detect()" else "arch.aarch64.detect()";

    var text: Io.Writer.Allocating = .init(b.allocator);
    const w = &text.writer;
    const fallback = levels[levels.len - 1].id;

    w.writeAll(
        \\const std = @import("std");
        \\const arch = @import("arch");
        \\const api = @import("api");
        \\
        \\
    ) catch @panic("OOM");
    writeLevels(w, LevelT, levels) catch @panic("OOM");
    w.print(
        "\npub var selected_level: ?arch.{s}.Level = null;\n",
        .{arch_name},
    ) catch @panic("OOM");
    var has_word = false;
    for (entries) |entry| {
        if (entry.kind == .word) {
            has_word = true;
            continue;
        }
        const sym = b.fmt("{s}_{s}_{s}", .{ prefix, fallback, entry.name });
        w.print(
            "pub var {f}: api.{f} = @extern(api.{f}, .{{ .name = \"{f}\", " ++
                ".visibility = .hidden }});\n",
            .{
                zig.fmtId(entry.name),
                zig.fmtId(entry.name),
                zig.fmtId(entry.name),
                zig.fmtString(sym),
            },
        ) catch @panic("OOM");
    }
    if (has_word) {
        w.writeAll("\nconst slots = struct {\n") catch @panic("OOM");
        for (entries) |entry| {
            if (entry.kind != .word) continue;
            const sym = b.fmt("{s}_{s}_{s}", .{ prefix, fallback, entry.name });
            w.print(
                "    var {f}: arch.word.Slot(api.{f}) = .{{\n" ++
                    "        .entry = @extern(*const arch.word.EntryFn(api.{f}), .{{\n" ++
                    "            .name = \"{f}\",\n" ++
                    "            .visibility = .hidden,\n" ++
                    "        }}),\n" ++
                    "    }};\n",
                .{
                    zig.fmtId(entry.name),
                    zig.fmtId(entry.name),
                    zig.fmtId(entry.name),
                    zig.fmtString(sym),
                },
            ) catch @panic("OOM");
        }
        w.writeAll("};\n") catch @panic("OOM");
        for (entries) |entry| {
            if (entry.kind != .word) continue;
            w.print("\npub inline fn {f}(", .{zig.fmtId(entry.name)}) catch @panic("OOM");
            for (0..entry.arity) |i| {
                if (i != 0) w.writeAll(", ") catch @panic("OOM");
                w.print("a{d}: arch.word.Param(api.{f}, {d})", .{
                    i,
                    zig.fmtId(entry.name),
                    i,
                }) catch @panic("OOM");
            }
            w.print(") arch.word.Return(api.{f}) {{\n    return slots.{f}.call(.{{ ", .{
                zig.fmtId(entry.name),
                zig.fmtId(entry.name),
            }) catch @panic("OOM");
            for (0..entry.arity) |i| {
                if (i != 0) w.writeAll(", ") catch @panic("OOM");
                w.print("a{d}", .{i}) catch @panic("OOM");
            }
            w.writeAll(" });\n}\n") catch @panic("OOM");
        }
    }
    w.writeAll("\npub const dispatched: bool = true;\n") catch @panic("OOM");
    w.print(
        "\npub fn init() callconv(.c) void {{\n" ++
            "    const chosen = {s}.select(&levels) orelse levels[levels.len - 1];\n" ++
            "    selected_level = chosen;\n",
        .{detect},
    ) catch @panic("OOM");
    for (entries) |entry| {
        switch (entry.kind) {
            .c => w.print(
                "    arch.install(api.{f}, &{f}, &levels, \"{f}\", \"{f}\", chosen);\n",
                .{
                    zig.fmtId(entry.name),
                    zig.fmtId(entry.name),
                    zig.fmtString(prefix),
                    zig.fmtString(entry.name),
                },
            ) catch @panic("OOM"),
            .word => w.print(
                "    arch.word.install(api.{f}, &slots.{f}, &levels, \"{f}\", \"{f}\", chosen);\n",
                .{
                    zig.fmtId(entry.name),
                    zig.fmtId(entry.name),
                    zig.fmtString(prefix),
                    zig.fmtString(entry.name),
                },
            ) catch @panic("OOM"),
        }
    }
    w.writeAll("}\n\n") catch @panic("OOM");
    if (auto_init) {
        if (mem.eql(u8, section, ".CRT$XLB")) {
            w.print(
                "fn initTls_{s}(\n" ++
                    "    hmodule: ?*anyopaque,\n" ++
                    "    reason: u32,\n" ++
                    "    reserved: ?*anyopaque,\n" ++
                    ") callconv(.winapi) void {{\n" ++
                    "    _ = hmodule;\n" ++
                    "    _ = reserved;\n" ++
                    "    if (reason == 1) init();\n" ++
                    "}}\n",
                .{prefix},
            ) catch @panic("OOM");
            w.print(
                "const init_entry_{s}: ?*const fn (?*anyopaque, u32, ?*anyopaque) " ++
                    "callconv(.winapi) void linksection(\"{f}\") = &initTls_{s};\n",
                .{ prefix, zig.fmtString(section), prefix },
            ) catch @panic("OOM");
            w.print(
                "comptime {{\n    @export(&init_entry_{s}, .{{ .name = \"{f}\", " ++
                    ".visibility = .hidden }});\n}}\n",
                .{ prefix, zig.fmtString(b.fmt("{s}_init_entry", .{prefix})) },
            ) catch @panic("OOM");
        } else if (mem.eql(u8, section, ".init_array")) {
            w.print(
                "comptime {{\n    @export(&init, .{{ .name = \"{f}\", " ++
                    ".visibility = .hidden }});\n}}\n",
                .{zig.fmtString(b.fmt("{s}_init", .{prefix}))},
            ) catch @panic("OOM");
            w.print(
                "var init_anchor: *const u8 = @extern(*const u8, .{{ .name = \"{f}\", " ++
                    ".visibility = .hidden }});\n" ++
                    "comptime {{\n    @export(&init_anchor, .{{ .name = \"{f}\", " ++
                    ".visibility = .hidden }});\n}}\n",
                .{
                    zig.fmtString(b.fmt("{s}_init_entry", .{prefix})),
                    zig.fmtString(b.fmt("{s}_init_anchor", .{prefix})),
                },
            ) catch @panic("OOM");
        } else {
            w.print(
                "const init_entry_{s}: *const fn () callconv(.c) void " ++
                    "linksection(\"{f}\") = &init;\n",
                .{ prefix, zig.fmtString(section) },
            ) catch @panic("OOM");
            w.print(
                "comptime {{\n    @export(&init_entry_{s}, .{{ .name = \"{f}\", " ++
                    ".visibility = .hidden }});\n}}\n",
                .{ prefix, zig.fmtString(b.fmt("{s}_init_entry", .{prefix})) },
            ) catch @panic("OOM");
        }
    }
    w.writeAll("\nfn panicEntry(ptr: [*]const u8, len: usize, ret_addr: usize) " ++
        "callconv(.c) noreturn {\n" ++
        "    std.lang.panic.call(ptr[0..len], ret_addr);\n}\n") catch @panic("OOM");
    w.print(
        "comptime {{\n    if (std.debug.runtime_safety) {{\n        @export(&panicEntry, " ++
            ".{{ .name = \"{f}\", .visibility = .hidden }});\n    }}\n}}\n",
        .{zig.fmtString(b.fmt("{s}_panic", .{prefix}))},
    ) catch @panic("OOM");
    return text.written();
}

fn generateDirect(
    b: *Build,
    target_arch: Target.Cpu.Arch,
    module_name: []const u8,
    names: []const []const u8,
) []const u8 {
    var text: Io.Writer.Allocating = .init(b.allocator);
    const w = &text.writer;
    const arch_name = switch (target_arch) {
        .x86_64 => "x86_64",
        .aarch64 => "aarch64",
        else => "x86_64",
    };
    w.print(
        "// generated for module {s}\n" ++
            "const std = @import(\"std\");\n" ++
            "const arch = @import(\"arch\");\n" ++
            "const api = @import(\"api\");\n" ++
            "const source = @import(\"source\");\n" ++
            "const arch_internal = @import(\"arch_internal\");\n\n" ++
            "pub const selected_level: ?arch.{s}.Level = null;\n" ++
            "pub const dispatched: bool = false;\n" ++
            "pub fn init() callconv(.c) void {{}}\n" ++
            "comptime {{\n    arch_internal.verify(source, api, ",
        .{ module_name, arch_name },
    ) catch @panic("OOM");
    writeNamesList(w, names) catch @panic("OOM");
    w.writeAll(");\n}\n") catch @panic("OOM");
    for (names) |name| {
        w.print("pub const {f} = source.{f};\n", .{
            zig.fmtId(name),
            zig.fmtId(name),
        }) catch @panic("OOM");
    }
    return text.written();
}

pub fn addVariants(
    b: *Build,
    dep: *Build.Dependency,
    module: *Build.Module,
    options: anytype,
) []const *Build.Step.Compile {
    const OptionsT = @TypeOf(options);
    const levels = options.levels[0..];
    const LevelT = LevelOf(@TypeOf(options.levels));
    const FeatureT = FeatureType(LevelT);
    const level_arch: Target.Cpu.Arch = if (FeatureT == Target.x86.Feature)
        .x86_64
    else
        .aarch64;
    const imports: []const Build.Module.Import = if (@hasField(OptionsT, "imports"))
        options.imports
    else
        &.{};
    const api: ?Build.LazyPath = if (@hasField(OptionsT, "api")) options.api else null;
    const names: []const []const u8 = if (@hasField(OptionsT, "names"))
        options.names
    else
        &.{};

    validateLevels(LevelT, levels);
    validatePrefix(options.prefix);
    if (api != null) validateNames(names);
    if (api == null and names.len != 0) {
        panic("arch: names were given without an api manifest", .{});
    }

    const resolved = module.resolved_target.?;
    if (resolved.result.cpu.arch != level_arch) {
        panic("arch: levels target {s}, module target is {s}", .{
            @tagName(level_arch), @tagName(resolved.result.cpu.arch),
        });
    }
    const optimize = module.optimize orelse .debug;
    const pic = module.pic;
    const empty_api = if (api == null)
        b.addWriteFiles().add("arch_empty_api.zig", "")
    else
        null;

    const objects = b.allocator.alloc(*Build.Step.Compile, levels.len) catch @panic("OOM");
    for (levels, 0..) |level_, i| {
        var query = resolved.query;
        query.cpu_model = .{ .explicit = level_.model };
        query.cpu_features_add = featureSetFor(FeatureT, level_.add);
        query.cpu_features_sub = .empty;
        const variant_target = b.resolveTargetQuery(query);

        // A fresh arch module for this variant's target, so the word-ABI
        // entry inlines the kernel with the level's CPU features. Replace a
        // caller-supplied `arch` import so every module in this object's
        // graph shares the one module instance.
        const arch_mod = b.createModule(.{
            .root_source_file = dep.path("src/root.zig"),
            .target = variant_target,
            .optimize = optimize,
        });
        const variant_imports = b.allocator.alloc(Build.Module.Import, imports.len + 1) catch
            @panic("OOM");
        var import_count: usize = 0;
        for (imports) |import| {
            if (mem.eql(u8, import.name, "arch")) continue;
            variant_imports[import_count] = import;
            import_count += 1;
        }
        variant_imports[import_count] = .{ .name = "arch", .module = arch_mod };
        import_count += 1;
        const vimports = variant_imports[0..import_count];

        const source_mod = b.createModule(.{
            .root_source_file = options.source,
            .target = variant_target,
            .optimize = optimize,
            .pic = pic,
        });
        for (vimports) |import| source_mod.addImport(import.name, import.module);

        const variant_options = b.addOptions();
        variant_options.addOption([]const u8, "prefix", options.prefix);
        variant_options.addOption([]const u8, "level", level_.id);
        variant_options.addOption(bool, "check_manifest", api != null);
        variant_options.addOption([]const []const u8, "names", names);

        const api_mod = b.createModule(.{
            .root_source_file = api orelse empty_api.?,
            .target = variant_target,
            .optimize = optimize,
            .imports = vimports,
        });

        const arch_internal_mod = b.createModule(.{
            .root_source_file = dep.path("src/internal.zig"),
            .target = variant_target,
            .optimize = optimize,
        });
        const wrapper_mod = b.createModule(.{
            .root_source_file = dep.path("src/wrapper.zig"),
            .target = variant_target,
            .optimize = optimize,
            .pic = pic,
            .imports = &.{
                .{ .name = "source", .module = source_mod },
                .{ .name = "arch", .module = arch_mod },
                .{ .name = "arch_internal", .module = arch_internal_mod },
                .{ .name = "variant_options", .module = variant_options.createModule() },
                .{ .name = "api", .module = api_mod },
            },
        });

        const object = b.addObject(.{
            .name = b.fmt("{s}-{s}", .{ options.prefix, level_.id }),
            .root_module = wrapper_mod,
        });
        object.link_function_sections = true;
        module.addObject(object);
        objects[i] = object;
    }
    return objects;
}

pub fn addResolved(
    b: *Build,
    dep: *Build.Dependency,
    options: anytype,
) *Build.Module {
    const OptionsT = @TypeOf(options);
    const levels = options.levels[0..];
    const LevelT = LevelOf(@TypeOf(options.levels));
    const FeatureT = FeatureType(LevelT);
    const level_arch: Target.Cpu.Arch = if (FeatureT == Target.x86.Feature)
        .x86_64
    else
        .aarch64;
    const names: []const []const u8 = options.names;
    const imports: []const Build.Module.Import = if (@hasField(OptionsT, "imports"))
        options.imports
    else
        &.{};
    const pic: ?bool = if (@hasField(OptionsT, "pic")) options.pic else null;
    const auto_init: bool = if (@hasField(OptionsT, "auto_init"))
        options.auto_init
    else
        true;
    const prefix_in: []const u8 = if (@hasField(OptionsT, "prefix"))
        options.prefix
    else
        "";

    validateNames(names);
    if (levels.len != 0) validateLevels(LevelT, levels);
    var prefix = prefix_in;
    if (prefix.len == 0) {
        const seed = b.fmt("{s}:{s}", .{ b.pkg_hash, options.name });
        const digest = std.hash.Wyhash.hash(0, seed);
        prefix = b.fmt("arch_{x:0>8}", .{@as(u32, @truncate(digest))});
    }
    validatePrefix(prefix);

    const target_arch = options.target.result.cpu.arch;
    const policy: Dispatch = if (@hasField(OptionsT, "dispatch"))
        options.dispatch
    else
        .auto;
    const best_is_guaranteed = policy == .auto and levels.len != 0 and
        target_arch == level_arch and targetGuarantees(LevelT, levels[0], options.target);
    const wants_dispatch = switch (policy) {
        .auto => dispatchByDefault(options.target) and !best_is_guaranteed,
        .runtime => true,
        .native => false,
    };
    const ofmt = options.target.result.ofmt;
    const coff_init = ofmt == .coff and options.target.result.os.tag == .windows;
    const dispatch = wants_dispatch and levels.len != 0 and target_arch == level_arch and
        (ofmt == .elf or ofmt == .macho or coff_init);
    const active_levels = if (dispatch) dispatchLevels(LevelT, levels, options.target) else levels;
    const section = switch (ofmt) {
        .elf => ".init_array",
        .macho => "__DATA,__mod_init_func",
        .coff => if (coff_init) ".CRT$XLB" else "",
        else => "",
    };

    const entries: []const Entry = if (dispatch) parseEntries(b, options.api, names) else &.{};
    const generated = if (dispatch)
        generateArch(b, LevelT, active_levels, entries, prefix, section, auto_init)
    else
        generateDirect(b, target_arch, options.name, names);

    const generated_path = b.addWriteFiles().add("resolved.zig", generated);
    const api_mod = b.createModule(.{
        .root_source_file = options.api,
        .target = options.target,
        .optimize = options.optimize,
        .imports = imports,
    });

    if (dispatch) {
        const fast = b.addModule(options.name, .{
            .root_source_file = generated_path,
            .target = options.target,
            .optimize = options.optimize,
            .pic = pic,
            .imports = &.{
                .{ .name = "api", .module = api_mod },
                .{ .name = "arch", .module = dep.module("arch") },
            },
        });
        if (auto_init and mem.eql(u8, section, ".init_array")) {
            const init_asm = b.addWriteFiles().add(
                b.fmt("{s}_init.S", .{prefix}),
                b.fmt(
                    ".section .init_array,\"aw\",@init_array\n" ++
                        ".balign 8\n.quad {s}_init\n" ++
                        ".globl {s}_init_entry\n" ++
                        ".hidden {s}_init_entry\n" ++
                        "{s}_init_entry:\n",
                    .{ prefix, prefix, prefix, prefix },
                ),
            );
            fast.addAssemblyFile(init_asm);
        }
        _ = addVariants(b, dep, fast, .{
            .source = options.source,
            .levels = active_levels,
            .prefix = prefix,
            .imports = imports,
            .api = options.api,
            .names = names,
        });
        return fast;
    }

    const source_mod = b.createModule(.{
        .root_source_file = options.source,
        .target = options.target,
        .optimize = options.optimize,
        .pic = pic,
        .imports = imports,
    });
    return b.addModule(options.name, .{
        .root_source_file = generated_path,
        .target = options.target,
        .optimize = options.optimize,
        .pic = pic,
        .imports = &.{
            .{ .name = "api", .module = api_mod },
            .{ .name = "arch", .module = dep.module("arch") },
            .{ .name = "arch_internal", .module = dep.module("arch_internal") },
            .{ .name = "source", .module = source_mod },
        },
    });
}
