const std = @import("std");

const level = @import("src/level.zig");

pub const Level = level.Level;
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
}

pub const Variants = struct {
    /// The file with `pub callconv(.c)` functions to compile once per level.
    source: std.Build.LazyPath,
    levels: []const Level,
    /// Every exported symbol starts with `<prefix>_<level>_`.
    prefix: []const u8,
    /// Extra modules the source file imports.
    imports: []const std.Build.Module.Import = &.{},
};

/// Compiles `options.source` once per level as an object and adds every
/// object to `compile`'s module. The source sees that level's CPU at
/// comptime; every `pub callconv(.c)` function is exported under a
/// level-suffixed name.
pub fn addVariants(
    b: *std.Build,
    dep: *std.Build.Dependency,
    module: *std.Build.Module,
    options: Variants,
) void {
    const resolved = module.resolved_target.?;
    const optimize = module.optimize orelse .debug;
    const pic = module.pic;

    for (options.levels) |level_| {
        var query = resolved.query;
        query.cpu_model = .{ .explicit = level.model(level_) };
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
        variant_options.addOption([]const u8, "level", level.name(level_));

        const wrapper_mod = b.createModule(.{
            .root_source_file = dep.path("src/wrapper.zig"),
            .target = variant_target,
            .optimize = optimize,
            .pic = pic,
            .imports = &.{
                .{ .name = "source", .module = source_mod },
                .{ .name = "arch_internal", .module = dep.module("arch_internal") },
                .{ .name = "variant_options", .module = variant_options.createModule() },
            },
        });

        const object = b.addObject(.{
            .name = b.fmt("{s}-{s}", .{ options.prefix, level.name(level_) }),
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
    levels: []const Level,
    prefix: []const u8,
    imports: []const std.Build.Module.Import = &.{},
};

/// Builds the level objects, then returns a module whose public variables are
/// already-resolved function pointers. A generated init-array function
/// installs the best level before `main`; the variables start at the lowest
/// level, so a call before the init array runs is still correct.
pub fn addResolved(
    b: *std.Build,
    dep: *std.Build.Dependency,
    options: Resolved,
) *std.Build.Module {
    const fallback = level.name(options.levels[options.levels.len - 1]);
    var text: std.Io.Writer.Allocating = .init(b.allocator);
    const w = &text.writer;
    w.writeAll(
        \\const api = @import("api");
        \\const arch = @import("arch");
        \\
        \\pub var selected_level: ?arch.Level = null;
        \\
    ) catch @panic("OOM");
    for (options.names) |name| {
        w.print(
            "pub var {s}: api.{s} = @extern(api.{s}, .{{ .name = " ++
                "\"{s}_{s}_{s}\", .visibility = .hidden }});\n",
            .{ name, name, name, options.prefix, fallback, name },
        ) catch @panic("OOM");
    }
    w.writeAll(
        \\
        \\fn install() callconv(.c) void {
        \\    const chosen = arch.select(arch.detect(), &arch.x86_64_levels) orelse .baseline;
        \\    selected_level = chosen;
        \\
    ) catch @panic("OOM");
    for (options.names) |name| {
        w.print(
            "    arch.install(api.{s}, &{s}, &arch.x86_64_levels, " ++
                "\"{s}\", \"{s}\", chosen);\n",
            .{ name, name, options.prefix, name },
        ) catch @panic("OOM");
    }
    w.writeAll("}\n\n") catch @panic("OOM");
    w.print(
        "export var {s}_init_entry: *const fn () callconv(.c) void " ++
            "linksection(\".init_array\") = &install;\n",
        .{options.prefix},
    ) catch @panic("OOM");

    const generated = b.addWriteFiles().add("resolved.zig", text.written());
    const api_mod = b.createModule(.{
        .root_source_file = options.api,
        .target = options.target,
        .optimize = options.optimize,
    });

    const fast = b.addModule(options.name, .{
        .root_source_file = generated,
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
    });
    return fast;
}
