#!/usr/bin/env python3
"""Audit generated variant objects against each level's need set.

Reads the manifest written by test/codegen/build.zig:
    arch <name>
    <object path> <need>...
Disassembles each object with llvm-objdump and reports instructions whose
feature is not listed in that level's need.
"""

import os
import re
import subprocess
import sys


SSE_RULES = [
    ("sse3", {"paddsub", "haddp", "hsubp", "movddup", "movshdup", "movsldup", "lddqu"}),
    ("ssse3", {"pshufb", "phadd", "phsub", "pmaddubsw", "pmulhrsw", "pabs", "palignr", "psign"}),
    ("sse4_1", {"blendp", "blendv", "pblend", "dpp", "extractps", "insertps", "packusdw",
               "pcmpeqq", "pextr", "pinsr", "pmaxs", "pmaxu", "pmins", "pminu", "pmovsx",
               "pmovzx", "pmuldq", "pmulld", "ptest", "roundp", "rounds"}),
    ("sse4_2", {"pcmpestri", "pcmpestrm", "pcmpistri", "pcmpistrm", "pcmpgtq", "crc32"}),
    ("popcnt", {"popcnt"}),
    ("lzcnt", {"lzcnt"}),
    ("bmi", {"andn", "bextr", "blsi", "blsmsk", "blsr", "tzcnt"}),
    ("bmi2", {"bzhi", "mulx", "pdep", "pext", "rorx", "sarx", "shlx", "shrx"}),
    ("aes", {"aesenc", "aesdec", "aesimc", "aeskeygenassist"}),
    ("pclmul", {"pclmulqdq"}),
    ("sha", {"sha1rnds4", "sha1nexte", "sha1msg1", "sha1msg2", "sha256rnds2", "sha256msg1", "sha256msg2"}),
    ("xsave", {"xsave", "xsave64", "xrstor", "xrstor64", "xsaveopt", "xsaveopt64"}),
    ("rdrand", {"rdrand"}),
    ("rdseed", {"rdseed"}),
    ("adx", {"adcx", "adox"}),
]

NON_AVX_V = {
    "verr", "verw", "vmcall", "vmclear", "vmlaunch", "vmload", "vmmcall",
    "vmptrld", "vmptrst", "vmread", "vmresume", "vmrun", "vmsave", "vmwrite",
    "vmxoff", "vmxon",
}


def parse_manifest(path):
    arch = None
    entries = []
    base = os.path.dirname(path)
    with open(path, encoding="utf-8") as f:
        for lineno, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            parts = line.split()
            if parts[0] == "arch" and len(parts) == 2:
                arch = parts[1]
            else:
                obj = os.path.join(base, parts[0])
                entries.append((obj, parts[1:]))
    if arch is None:
        raise SystemExit(f"{path}: no arch line")
    return arch, entries


def disassemble(obj):
    out = subprocess.check_output(
        ["llvm-objdump", "-d", "--no-show-raw-insn", obj],
        text=True,
        stderr=subprocess.DEVNULL,
    )
    insns = []
    for line in out.splitlines():
        m = re.match(r"^\s+[0-9a-f]+:\s+([a-z0-9_.]+)\s*(.*)$", line)
        if m:
            insns.append((m.group(1), m.group(2)))
    return insns


def required_x86(mnemonic, operands):
    req = set()
    text = operands
    if re.search(r"%zmm\d+", text):
        req.add("avx512f")
        if mnemonic.startswith("vp"):
            req.add("avx512bw")
    if re.search(r"%k[0-7]\b", text):
        req.add("avx512f")
    if re.search(r"%ymm\d+", text):
        req.add("avx")
        if mnemonic.startswith("vp") and mnemonic not in ("vpxor", "vpor", "vpand", "vpandn"):
            req.add("avx2")
    if mnemonic.startswith("v") and mnemonic not in NON_AVX_V:
        req.add("avx")
    if mnemonic.startswith(("vextracti128", "vinserti128")):
        req.add("avx2")
    if "64x4" in mnemonic:
        req.add("avx512dq")
    if mnemonic.startswith("vpternlog"):
        req.add("avx512f")
    if mnemonic.startswith("vpermb"):
        req.add("avx512vbmi")
    for feature, names in SSE_RULES:
        for name in names:
            if mnemonic.startswith(name):
                req.add(feature)
                break
    return req


def required_aarch64(mnemonic, operands):
    req = set()
    if mnemonic.startswith("aes"):
        req.add("aes")
    if mnemonic.startswith("pmull"):
        req.add("pmull")
    if mnemonic.startswith("sha1"):
        req.add("sha1")
    if mnemonic.startswith("sha256"):
        req.add("sha2")
    if mnemonic.startswith("sha3"):
        req.add("sha3")
    if mnemonic.startswith("sha512"):
        req.add("sha512")
    if mnemonic.startswith("crc32"):
        req.add("crc32")
    if re.search(r"\bz\d+\b", operands) or re.search(r"\bp[0-7]\b", operands):
        req.add("sve")
    if mnemonic in ("ptrue", "ptest", "whilelo", "whilels", "whilele", "whilelt"):
        req.add("sve")
    return req


def main(argv):
    if len(argv) != 2:
        print(f"usage: {argv[0]} <manifest>", file=sys.stderr)
        return 2
    arch, entries = parse_manifest(argv[1])
    bad = False
    for obj, need in entries:
        have = set(need)
        for mnemonic, operands in disassemble(obj):
            if arch == "x86_64":
                req = required_x86(mnemonic, operands)
            elif arch == "aarch64":
                req = required_aarch64(mnemonic, operands)
            else:
                raise SystemExit(f"unsupported arch {arch}")
            missing = sorted(req - have)
            if missing:
                print(f"{obj}: {mnemonic} {operands}: needs {', '.join(missing)}", file=sys.stderr)
                bad = True
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
