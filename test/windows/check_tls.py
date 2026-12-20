#!/usr/bin/env python3
"""Check a Windows PE's TLS callback list.

A Windows generated module installs its table from a TLS callback in
`.CRT$XLB`; the loader calls the callback with reason 1 (DLL_PROCESS_ATTACH)
before the entry point. This script checks that the PE has a TLS directory,
that the callback list is non-empty, and that every callback points into an
executable section.

Usage: check_tls.py <exe> <expected-callbacks>
"""

import struct
import sys


def fail(message):
    raise SystemExit(message)


def read_pe(path):
    with open(path, "rb") as f:
        data = f.read()
    if data[:2] != b"MZ":
        fail(f"{path}: not a PE file")
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    if data[pe : pe + 4] != b"PE\0\0":
        fail(f"{path}: missing PE signature")
    coff = pe + 4
    sections_count = struct.unpack_from("<H", data, coff + 2)[0]
    optional_size = struct.unpack_from("<H", data, coff + 16)[0]
    optional = coff + 20
    magic = struct.unpack_from("<H", data, optional)[0]
    if magic == 0x20B:
        image_base = struct.unpack_from("<Q", data, optional + 24)[0]
        data_dirs = optional + 112
    elif magic == 0x10B:
        image_base = struct.unpack_from("<I", data, optional + 28)[0]
        data_dirs = optional + 96
    else:
        fail(f"{path}: unsupported optional header magic {magic:#x}")
    tls_rva, tls_size = struct.unpack_from("<II", data, data_dirs + 9 * 8)
    if tls_rva == 0 or tls_size == 0:
        fail(f"{path}: no TLS directory")

    sections = []
    section_off = optional + optional_size
    for i in range(sections_count):
        off = section_off + i * 40
        name = data[off : off + 8].split(b"\0", 1)[0].decode("ascii", "replace")
        virtual_size, virtual_address, raw_size, raw_ptr = struct.unpack_from(
            "<IIII", data, off + 8
        )
        characteristics = struct.unpack_from("<I", data, off + 36)[0]
        sections.append(
            {
                "name": name,
                "vaddr": virtual_address,
                "vsize": virtual_size,
                "raw_size": raw_size,
                "raw_ptr": raw_ptr,
                "exec": bool(characteristics & 0x20000000),
            }
        )

    def rva_to_off(rva):
        for s in sections:
            size = max(s["vsize"], s["raw_size"])
            if s["vaddr"] <= rva < s["vaddr"] + size:
                return s["raw_ptr"] + (rva - s["vaddr"])
        fail(f"{path}: RVA {rva:#x} is outside every section")

    tls_off = rva_to_off(tls_rva)
    callbacks_va = struct.unpack_from("<Q", data, tls_off + 24)[0]
    if callbacks_va == 0:
        fail(f"{path}: TLS callback list is null")
    callbacks_off = rva_to_off(callbacks_va - image_base)
    callbacks = []
    while True:
        callback = struct.unpack_from("<Q", data, callbacks_off)[0]
        callbacks_off += 8
        if callback == 0:
            break
        callbacks.append(callback)
        if len(callbacks) > 32:
            fail(f"{path}: TLS callback list has no terminator")
    if not callbacks:
        fail(f"{path}: TLS callback list is empty")
    for callback in callbacks:
        rva = callback - image_base
        section = next(
            (s for s in sections if s["vaddr"] <= rva < s["vaddr"] + max(s["vsize"], s["raw_size"])),
            None,
        )
        if section is None or not section["exec"]:
            fail(f"{path}: callback {callback:#x} is not in an executable section")
    return callbacks


def main(argv):
    if len(argv) != 3:
        print(f"usage: {argv[0]} <exe> <expected-callbacks>", file=sys.stderr)
        return 2
    callbacks = read_pe(argv[1])
    expected = int(argv[2], 0)
    if len(callbacks) != expected:
        fail(f"{argv[1]}: {len(callbacks)} TLS callbacks, expected {expected}")
    print(f"{argv[1]}: {len(callbacks)} TLS callbacks")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
