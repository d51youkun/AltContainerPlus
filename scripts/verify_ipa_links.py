#!/usr/bin/env python3
"""Verify dynamic-link integrity of a packaged StickContainer IPA.

Added after 9.4.2 crashed instantly on launch: AltSign became a
dynamic framework, but its own dependency
@rpath/openssl.framework/openssl (OpenSSL 1.0.2-era, built as part
of the AltSign scheme) was never embedded. The only OpenSSL in the
IPA was upstream's OpenSSL.framework (3.6.x, capital O), which
matched case-insensitively but lacks symbols AltSign imports
(_sk_new, _sk_push, _sk_pop_free,
_OPENSSL_add_all_algorithms_noconf), so dyld killed the host at
launch.

This check fails the build unless, for the host SwiftUI framework,
the built-in store and AltSign itself:
  * every @rpath dependency resolves (case-sensitively) to a file
    inside Payload/LiveContainer.app/Frameworks, and
  * every symbol imported from AltSign / openssl is actually
    exported by the embedded copy, and
  * every embedded framework's Info.plist CFBundleExecutable
    names a file that exists inside that framework (external
    signers such as isideload locate the binary that way;
    9.4.3 shipped AltOpenSSL.framework with
    CFBundleExecutable="openssl" after renaming the binary).

Usage: verify_ipa_links.py <StickContainer.ipa>
"""
import plistlib
import re
import struct
import sys
import zipfile
from collections import defaultdict

APP = "Payload/LiveContainer.app"
FRAMEWORKS = APP + "/Frameworks"
CHECKED = [
    FRAMEWORKS + "/LiveContainerSwiftUI.framework/LiveContainerSwiftUI",
    FRAMEWORKS + "/StoreApp.framework/StoreApp",
    FRAMEWORKS + "/AltSign.framework/AltSign",
    # ZSign (JIT-less signing) needs upstream's OpenSSL 3.6.x;
    # AltSign needs its own 1.0.2-era copy, renamed AltOpenSSL
    # at packaging time so the two do not collide by case.
    FRAMEWORKS + "/ZSign.dylib",
]
SYMBOL_CHECKED_DEPS = (
    "AltSign.framework/AltSign",
    "AltOpenSSL.framework/AltOpenSSL",
    "OpenSSL.framework/OpenSSL",
)


def load_commands(data):
    off = 0
    magic, = struct.unpack_from("<I", data, 0)
    if magic in (0xCAFEBABE, 0xCAFEBABF):
        count, = struct.unpack_from(">I", data, 4)
        for i in range(count):
            cputype, _, offset, _, _ = struct.unpack_from(">IIIII", data, 8 + i * 20)
            if cputype == 0x0100000C:  # arm64
                off = offset
    _, _, _, _, ncmds, _, _, _ = struct.unpack_from("<IiiIIIII", data, off)
    cmds = []
    pos = off + 32
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, pos)
        cmds.append((cmd, pos, cmdsize))
        pos += cmdsize
    return off, cmds


def dylib_paths(data):
    """Load commands in ordinal order (1-based for chained imports)."""
    _, cmds = load_commands(data)
    paths = []
    for cmd, pos, size in cmds:
        if cmd in (0xC, 0x80000018, 0x8000001F):  # LOAD_DYLIB / WEAK / REEXPORT
            str_off, = struct.unpack_from("<I", data, pos + 8)
            paths.append(data[pos + str_off:pos + size].split(b"\0")[0].decode())
    return paths


def rpaths(data):
    _, cmds = load_commands(data)
    out = []
    for cmd, pos, size in cmds:
        if cmd == 0x8000001C:  # LC_RPATH
            str_off, = struct.unpack_from("<I", data, pos + 8)
            out.append(data[pos + str_off:pos + size].split(b"\0")[0].decode())
    return out


def chained_imports(data):
    """(library ordinal, symbol) pairs from LC_DYLD_CHAINED_FIXUPS."""
    off, cmds = load_commands(data)
    out = []
    for cmd, pos, _ in cmds:
        if cmd != 0x80000034:
            continue
        data_off, _ = struct.unpack_from("<II", data, pos + 8)
        base = off + data_off
        _, _, imports_off, symbols_off, count, _, _ = struct.unpack_from(
            "<IIIIIII", data, base)
        for i in range(count):
            value, = struct.unpack_from("<I", data, base + imports_off + i * 4)
            lib = value & 0xFF
            name_offset = value >> 9
            symbol = data[base + symbols_off + name_offset:].split(b"\0")[0].decode()
            out.append((lib, symbol))
    return out


def exports(data):
    off, cmds = load_commands(data)
    out = set()
    for cmd, pos, _ in cmds:
        trie = None
        if cmd in (0x80000022, 0x22):  # LC_DYLD_INFO(_ONLY)
            fields = struct.unpack_from("<IIIIIIIIIIII", data, pos + 8)
            if fields[9]:
                trie = data[off + fields[8]:off + fields[8] + fields[9]]
        elif cmd == 0x80000033:  # LC_DYLD_EXPORTS_TRIE
            data_off, data_size = struct.unpack_from("<II", data, pos + 8)
            trie = data[off + data_off:off + data_off + data_size]
        if not trie:
            continue

        def uleb(index):
            result = shift = 0
            while True:
                byte = trie[index]
                index += 1
                result |= (byte & 0x7F) << shift
                shift += 7
                if not byte & 0x80:
                    return result, index

        stack = [(0, "")]
        while stack:
            index, prefix = stack.pop()
            terminal = trie[index]
            index += 1
            if terminal:
                if prefix:
                    out.add(prefix)
                index += terminal
            children = trie[index]
            index += 1
            for _ in range(children):
                end = trie.index(b"\0", index)
                label = trie[index:end].decode()
                index = end + 1
                child, index = uleb(index)
                stack.append((child, prefix + label))
    return out


def main():
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    archive = zipfile.ZipFile(sys.argv[1])
    names = set(archive.namelist())
    failures = []

    def read(name):
        return archive.read(name)

    # The single dynamic AltSign copy and ITS openssl must both ship.
    for required in ("AltSign.framework/AltSign", "AltOpenSSL.framework/AltOpenSSL",
                     "OpenSSL.framework/OpenSSL"):
        if FRAMEWORKS + "/" + required not in names:
            failures.append(f"missing embedded framework: {required}")

    # 9.4.4: every embedded framework's Info.plist must name an
    # executable that actually exists inside the framework.
    # 9.4.3 renamed openssl.framework's binary to AltOpenSSL but
    # left CFBundleExecutable="openssl"; dyld was fine (install
    # names were rewritten), but external signers such as
    # isideload/iloader locate the binary via CFBundleExecutable
    # and failed signing with "AltOpenSSL.framework/openssl:
    # No such file or directory".
    framework_plists = sorted(
        name for name in names
        if re.fullmatch(re.escape(FRAMEWORKS) + r"/[^/]+\.framework/Info\.plist", name))
    for plist_name in framework_plists:
        framework_dir = plist_name.rsplit("/", 1)[0]
        try:
            info = plistlib.loads(read(plist_name))
        except Exception as error:
            failures.append(f"{plist_name}: unreadable Info.plist ({error})")
            continue
        executable = info.get("CFBundleExecutable")
        if not executable:
            failures.append(f"{plist_name}: CFBundleExecutable missing")
            continue
        executable_path = framework_dir + "/" + executable
        status = "ok" if executable_path in names else "MISSING"
        print(f"{framework_dir}: CFBundleExecutable={executable} -> {status}")
        if executable_path not in names:
            failures.append(
                f"{plist_name}: CFBundleExecutable {executable!r} "
                f"not found at {executable_path}")

    export_cache = {}

    def dep_exports(rel_path):
        if rel_path not in export_cache:
            export_cache[rel_path] = exports(read(FRAMEWORKS + "/" + rel_path))
        return export_cache[rel_path]

    for binary in CHECKED:
        if binary not in names:
            failures.append(f"missing binary: {binary}")
            continue
        data = read(binary)
        libs = dylib_paths(data)
        print(f"{binary}: rpaths={rpaths(data)}")
        for lib in libs:
            if lib.startswith("@rpath/"):
                rel = lib[len("@rpath/"):]
                target = FRAMEWORKS + "/" + rel
                status = "ok" if target in names else "MISSING"
                print(f"  {lib} -> {status}")
                if target not in names:
                    failures.append(f"{binary}: unresolved dependency {lib}")
        imports = defaultdict(set)
        for ordinal, symbol in chained_imports(data):
            if 1 <= ordinal <= len(libs):
                imports[libs[ordinal - 1]].add(symbol)
        for dep in SYMBOL_CHECKED_DEPS:
            needed = imports.get("@rpath/" + dep, set())
            if not needed:
                continue
            if FRAMEWORKS + "/" + dep not in names:
                continue  # already reported as missing above
            missing = sorted(needed - dep_exports(dep))
            print(f"  imports from {dep}: {len(needed)}, missing: {len(missing)}")
            for symbol in missing:
                failures.append(f"{binary}: symbol {symbol} not exported by {dep}")

    if failures:
        print("\nIPA LINK VERIFICATION FAILED:")
        for failure in failures:
            print(" -", failure)
        return 1
    print("\nIPA link verification passed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
