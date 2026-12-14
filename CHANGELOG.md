# Changelog

All notable changes to arch are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- `arch.detect()` reads CPUID and XCR0 and returns a runtime feature set.
- `arch.addVariants()` compiles one kernel file once per x86-64 level.
- `arch.addResolved()` generates a module of resolved function pointers and
  installs the best level from `.init_array`.
