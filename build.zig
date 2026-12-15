const std = @import("std");

const level = @import("src/level.zig");

pub const Level = level.Level;
pub const x86_64 = level.x86_64;
pub const x86_64_levels = level.x86_64_levels;

pub fn build(b: *std.Build) void {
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

pub const Variants = struct {
    /// The file with `pub callconv(.c)` functions to compile once per level.
    source: std.Build.LazyPath,
    /// Levels best first. The last entry is the fallback.
    levels: []const Level,
    /// Every exported symbol starts with `<prefix>_<level>_`.
    prefix: []const u8,
    /// Extra modules the source file imports.
    imports: []const std.Build.Module.Import = &.{},
    /// Optional type-only manifest: `pub const sum = *const fn (...) callconv(.c) ...;`
    api: ?std.Build.LazyPath = null,
    /// Manifest entries to export and check. Required when `api` is set.
    names: []const []const u8 = &.{},
};

/// Compiles `options.source` once per level as an object and adds every
/// object to `module`. The source sees that level's CPU at comptime; every
/// `pub callconv(.c)` function is exported under a level-suffixed hidden
/// name. With `api` set, only `names` are exported, and every manifest type
/// must match the kernel's function type.
pub fn addVariants(
    b: *std.Build,
    dep: *std.Build.Dependency,
    module: *std.Build.Module,
    options: Variants,
) void {
    validateLevels(options.levels);
    validatePrefix(options.prefix);
    if (options.api != null) validateNames(options.names);
    if (options.api == null and options.names.len != 0) {
        std.debug.panic("arch: names were given without an api manifest", .{});
    }

    const resolved = module.resolved_target.?;
    const optimize = module.optimize orelse .debug;
    const pic = module.pic;
    const empty_api = if (options.api == null)
        b.addWriteFiles().add("arch_empty_api.zig", "")
    else
        null;

    for (options.levels) |level_| {
        var query = resolved.query;
        query.cpu_model = .{ .explicit = level_.model };
        query.cpu_features_add = std.Target.x86.featureSet(level_.add);
        query.cpu_features_sub = .empty;
        const variant_target = b.resolveTargetQuery(query);

        const source_mod = b.createModule(.{
            .root_source_file = options.source,
            .target = variant_target,
            .optimize = optimize,
            .pic = pic,
        });
        for (options.imports) |import| source_mod.addImport(import.name, import.module);

        const variant_options = b.addOptions();
        variant_options.addOption([]const u8, "prefix", options.prefix);
        variant_options.addOption([]const u8, "level", level_.id);
        variant_options.addOption(bool, "check_manifest", options.api != null);
        variant_options.addOption([]const []const u8, "names", options.names);

        const api_mod = b.createModule(.{
            .root_source_file = options.api orelse empty_api.?,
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
                .{ .name = "arch_internal", .module = dep.module("arch_internal") },
                .{ .name = "variant_options", .module = variant_options.createModule() },
                .{ .name = "api", .module = api_mod },
            },
        });

        const object = b.addObject(.{
            .name = b.fmt("{s}-{s}", .{ options.prefix, level_.id }),
            .root_module = wrapper_mod,
        });
        // One function per section, so a link that calls one kernel does not
        // keep the rest of the level.
        object.link_function_sections = true;
        module.addObject(object);
    }
}

pub const Resolved = struct {
    /// The public module name the generated table is registered under.
    name: []const u8,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    pic: ?bool = null,
    /// The file with `pub callconv(.c)` functions to compile once per level.
    source: std.Build.LazyPath,
    /// A type-only manifest: `pub const sum = *const fn (...) callconv(.c) ...;`
    api: std.Build.LazyPath,
    /// The manifest entries to expose. One per exported function.
    names: []const []const u8,
    /// Levels best first. The last entry is the fallback. Empty selects the
    /// direct, non-dispatching module.
    levels: []const Level,
    /// Symbol prefix. Empty derives one from the package and module name.
    prefix: []const u8 = "",
    imports: []const std.Build.Module.Import = &.{},
};

/// Builds the level objects, then returns a module whose public variables are
/// already-resolved function pointers. A generated init function installs
/// the best level before `main`; the variables start at the lowest level, so
/// a call before the init function runs is still correct. On targets with no
/// supported init section (non-x86, COFF), the module re-exports the source
/// functions directly and `selected_level` is null.
pub fn addResolved(
    b: *std.Build,
    dep: *std.Build.Dependency,
    options_in: Resolved,
) *std.Build.Module {
    var options = options_in;
    validateNames(options.names);
    if (options.levels.len != 0) validateLevels(options.levels);
    if (options.prefix.len == 0) {
        const seed = b.fmt("{s}:{s}", .{ b.pkg_hash, options.name });
        const digest = std.hash.Wyhash.hash(0, seed);
        options.prefix = b.fmt("arch_{x:0>8}", .{@as(u32, @truncate(digest))});
    }
    validatePrefix(options.prefix);

    const dispatch = options.levels.len != 0 and
        options.target.result.cpu.arch == .x86_64 and
        (options.target.result.ofmt == .elf or options.target.result.ofmt == .macho);
    const section = switch (options.target.result.ofmt) {
        .elf => ".init_array",
        .macho => "__DATA,__mod_init_func",
        else => "",
    };

    const generated = if (dispatch)
        generateArch(b, options, section)
    else
        generateDirect(b, options);

    const generated_path = b.addWriteFiles().add("resolved.zig", generated);
    const api_mod = b.createModule(.{
        .root_source_file = options.api,
        .target = options.target,
        .optimize = options.optimize,
    });

    if (dispatch) {
        const fast = b.addModule(options.name, .{
            .root_source_file = generated_path,
            .target = options.target,
            .optimize = options.optimize,
            .pic = options.pic,
            .imports = &.{
                .{ .name = "api", .module = api_mod },
                .{ .name = "arch", .module = dep.module("arch") },
            },
        });
        addVariants(b, dep, fast, .{
            .source = options.source,
            .levels = options.levels,
            .prefix = options.prefix,
            .imports = options.imports,
            .api = options.api,
            .names = options.names,
        });
        return fast;
    }

    const source_mod = b.createModule(.{
        .root_source_file = options.source,
        .target = options.target,
        .optimize = options.optimize,
        .pic = options.pic,
        .imports = options.imports,
    });
    return b.addModule(options.name, .{
        .root_source_file = generated_path,
        .target = options.target,
        .optimize = options.optimize,
        .pic = options.pic,
        .imports = &.{
            .{ .name = "api", .module = api_mod },
            .{ .name = "arch", .module = dep.module("arch") },
            .{ .name = "arch_internal", .module = dep.module("arch_internal") },
            .{ .name = "source", .module = source_mod },
        },
    });
}

fn validateLevels(levels: []const Level) void {
    if (levels.len == 0) {
        std.debug.panic("arch: levels must not be empty", .{});
    }
    for (levels, 0..) |lvl, i| {
        if (!isSymbolFragment(lvl.id)) {
            std.debug.panic("arch: level id {s} is not letters, digits, '_' or '-'", .{lvl.id});
        }
        if (!isStdModel(lvl.model)) {
            std.debug.panic(
                "arch: level {s} uses a CPU model not in std.Target.x86.cpu",
                .{lvl.id},
            );
        }
        for (levels[0..i]) |prev| {
            if (std.mem.eql(u8, prev.id, lvl.id)) {
                std.debug.panic("arch: duplicate level id {s}", .{lvl.id});
            }
        }
        var available = lvl.model.features;
        for (lvl.add) |f| available.addFeature(@intCast(@backingInt(f)));
        available.populateDependencies(std.Target.Cpu.Arch.x86_64.allFeaturesList());
        for (lvl.need) |f| {
            if (!available.isEnabled(@intCast(@backingInt(f)))) {
                std.debug.panic(
                    "arch: level {s} needs {s}, which its model and add do not enable",
                    .{ lvl.id, @tagName(f) },
                );
            }
        }
    }
}

fn isSymbolFragment(text: []const u8) bool {
    if (text.len == 0) return false;
    for (text) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '_' or c == '-')) return false;
    }
    return true;
}

fn validatePrefix(prefix: []const u8) void {
    if (!std.zig.isValidId(prefix)) {
        std.debug.panic("arch: prefix {q} is not a Zig identifier", .{prefix});
    }
}

fn validateNames(names: []const []const u8) void {
    if (names.len == 0) {
        std.debug.panic("arch: names must not be empty", .{});
    }
    for (names, 0..) |name, i| {
        if (!std.zig.isValidId(name)) {
            std.debug.panic("arch: {q} is not a Zig identifier", .{name});
        }
        for (names[0..i]) |prev| {
            if (std.mem.eql(u8, prev, name)) {
                std.debug.panic("arch: duplicate name {q}", .{name});
            }
        }
    }
}

fn isStdModel(model: *const std.Target.Cpu.Model) bool {
    inline for (@typeInfo(std.Target.x86.cpu).@"struct".decl_names) |name| {
        if (model == &@field(std.Target.x86.cpu, name)) return true;
    }
    return false;
}

fn writeFeatureList(w: *std.Io.Writer, features: []const std.Target.x86.Feature) !void {
    if (features.len == 0) {
        try w.writeAll("&.{}");
        return;
    }
    try w.writeAll("&.{ ");
    for (features) |f| {
        try w.print(".{f}, ", .{std.zig.fmtId(@tagName(f))});
    }
    try w.writeAll("}");
}

fn writeLevels(w: *std.Io.Writer, levels: []const Level) !void {
    try w.writeAll("const levels = [_]arch.Level{\n");
    for (levels) |lvl| {
        try w.writeAll("    .{\n");
        try w.print("        .id = \"{f}\",\n", .{std.zig.fmtString(lvl.id)});
        try w.print("        .model = &std.Target.x86.cpu.{f},\n", .{
            std.zig.fmtId(lvl.model.name),
        });
        try w.writeAll("        .add = ");
        try writeFeatureList(w, lvl.add);
        try w.writeAll(",\n        .need = ");
        try writeFeatureList(w, lvl.need);
        try w.writeAll(",\n    },\n");
    }
    try w.writeAll("};\n");
}

fn writeNamesList(w: *std.Io.Writer, names: []const []const u8) !void {
    try w.writeAll("&[_][]const u8{ ");
    for (names) |name| {
        try w.print("\"{f}\", ", .{std.zig.fmtString(name)});
    }
    try w.writeAll("}");
}

fn generateArch(b: *std.Build, options: Resolved, section: []const u8) []const u8 {
    var text: std.Io.Writer.Allocating = .init(b.allocator);
    const w = &text.writer;
    const fallback = options.levels[options.levels.len - 1].id;

    w.writeAll(
        \\const std = @import("std");
        \\const arch = @import("arch");
        \\const api = @import("api");
        \\
        \\
    ) catch @panic("OOM");
    writeLevels(w, options.levels) catch @panic("OOM");
    w.writeAll("\npub var selected_level: ?arch.Level = null;\n") catch @panic("OOM");
    for (options.names) |name| {
        const sym = b.fmt("{s}_{s}_{s}", .{ options.prefix, fallback, name });
        w.print(
            "pub var {f}: api.{f} = @extern(api.{f}, .{{ .name = \"{f}\", " ++
                ".visibility = .hidden }});\n",
            .{
                std.zig.fmtId(name),
                std.zig.fmtId(name),
                std.zig.fmtId(name),
                std.zig.fmtString(sym),
            },
        ) catch @panic("OOM");
    }
    w.writeAll(
        \\
        \\fn install() callconv(.c) void {
        \\    const chosen = arch.detect().select(&levels) orelse levels[levels.len - 1];
        \\    selected_level = chosen;
        \\
    ) catch @panic("OOM");
    for (options.names) |name| {
        w.print(
            "    arch.install(api.{f}, &{f}, &levels, \"{f}\", \"{f}\", chosen);\n",
            .{
                std.zig.fmtId(name),
                std.zig.fmtId(name),
                std.zig.fmtString(options.prefix),
                std.zig.fmtString(name),
            },
        ) catch @panic("OOM");
    }
    w.writeAll("}\n\n") catch @panic("OOM");
    w.print(
        "const init_entry: *const fn () callconv(.c) void " ++
            "linksection(\"{f}\") = &install;\n",
        .{std.zig.fmtString(section)},
    ) catch @panic("OOM");
    w.print(
        "comptime {{\n    @export(&init_entry, .{{ .name = \"{f}\", " ++
            ".visibility = .hidden }});\n}}\n",
        .{std.zig.fmtString(b.fmt("{s}_init_entry", .{options.prefix}))},
    ) catch @panic("OOM");
    w.writeAll("\nfn panicEntry(ptr: [*]const u8, len: usize, ret_addr: usize) " ++
        "callconv(.c) noreturn {\n" ++
        "    std.lang.panic.call(ptr[0..len], ret_addr);\n}\n") catch @panic("OOM");
    w.print(
        "comptime {{\n    if (std.debug.runtime_safety) {{\n        @export(&panicEntry, " ++
            ".{{ .name = \"{f}\", .visibility = .hidden }});\n    }}\n}}\n",
        .{std.zig.fmtString(b.fmt("{s}_panic", .{options.prefix}))},
    ) catch @panic("OOM");
    return text.written();
}

fn generateDirect(b: *std.Build, options: Resolved) []const u8 {
    var text: std.Io.Writer.Allocating = .init(b.allocator);
    const w = &text.writer;
    w.writeAll(
        \\const std = @import("std");
        \\const arch = @import("arch");
        \\const api = @import("api");
        \\const source = @import("source");
        \\const arch_internal = @import("arch_internal");
        \\
        \\pub const selected_level: ?arch.Level = null;
        \\comptime {
        \\    arch_internal.verify(source, api,
    ) catch @panic("OOM");
    writeNamesList(w, options.names) catch @panic("OOM");
    w.writeAll(");\n}\n") catch @panic("OOM");
    for (options.names) |name| {
        w.print("pub const {f} = source.{f};\n", .{
            std.zig.fmtId(name),
            std.zig.fmtId(name),
        }) catch @panic("OOM");
    }
    return text.written();
}
