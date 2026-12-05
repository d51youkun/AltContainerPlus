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
  * every @rpath dependency resolves (case-sensitively) through
    the binary's OWN LC_RPATH entries — @executable_path and
    @loader_path expanded the way dyld expands them — to a file
    inside the IPA, and
  * every symbol imported from AltSign / openssl is actually
    exported by the embedded copy, and
  * every embedded framework's Info.plist CFBundleExecutable
    names a file that exists inside that framework (external
    signers such as isideload locate the binary that way;
    9.4.3 shipped AltOpenSSL.framework with
    CFBundleExecutable="openssl" after renaming the binary).

9.4.5: resolution used to be "a file with this name exists
somewhere in Frameworks", which passed 9.4.4 even though
StoreApp could not load AltSign on device. StoreApp runs as a
guest framework inside the host, and in that process
@executable_path does not point at the host .app — dyld tried
StoreApp.framework/Frameworks (from the only rpath StoreApp
carried, @executable_path/Frameworks) and gave up. Binaries
that load in the guest process (StoreApp, AltSign) are
therefore also checked with @executable_path expanded to the
binary's own directory, which is what dyld effectively did;
they must self-resolve there too (in practice via an
@loader_path/.. rpath).

Usage: verify_ipa_links.py <StickContainer.ipa>
"""
import plistlib
import posixpath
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
# Binaries that must also resolve their dependencies when the
# loading process's executable is the guest framework binary
# itself, not the host app (see the 9.4.5 note above).
GUEST_CONTEXT = {
    FRAMEWORKS + "/StoreApp.framework/StoreApp",
    FRAMEWORKS + "/AltSign.framework/AltSign",
}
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

    def dep_exports(path):
        if path not in export_cache:
            export_cache[path] = exports(read(path))
        return export_cache[path]

    def resolve(binary, lib, executable_dir):
        """Resolve an @rpath dependency the way dyld does for
        this binary: expand each of its own LC_RPATH entries
        (@executable_path = the loading process's executable
        directory, @loader_path = this binary's directory)
        and return the first candidate that exists in the
        IPA, plus every candidate tried. Absolute rpaths
        (e.g. /usr/lib/swift) are system locations and cannot
        be checked inside the IPA, so they are skipped."""
        rel = lib[len("@rpath/"):]
        loader_dir = posixpath.dirname(binary)
        tried = []
        for rpath in rpaths(read(binary)):
            if rpath.startswith("@executable_path"):
                base = executable_dir + rpath[len("@executable_path"):]
            elif rpath.startswith("@loader_path"):
                base = loader_dir + rpath[len("@loader_path"):]
            else:
                continue
            candidate = posixpath.normpath(base + "/" + rel)
            tried.append(candidate)
            if candidate in names:
                return candidate, tried
        return None, tried

    for binary in CHECKED:
        if binary not in names:
            failures.append(f"missing binary: {binary}")
            continue
        data = read(binary)
        libs = dylib_paths(data)
        print(f"{binary}: rpaths={rpaths(data)}")
        # Host context: the main executable is the host app.
        # Guest context (StoreApp / AltSign only): the main
        # executable is the guest framework binary itself, so
        # @executable_path expands to its own directory —
        # the expansion dyld effectively used when 9.4.4's
        # StoreApp failed to load AltSign on device.
        contexts = [("host", APP)]
        if binary in GUEST_CONTEXT:
            contexts.append(("guest", posixpath.dirname(binary)))
        resolved = {}
        for lib in libs:
            if not lib.startswith("@rpath/"):
                continue
            for context_name, executable_dir in contexts:
                target, tried = resolve(binary, lib, executable_dir)
                status = f"ok ({target})" if target else "MISSING"
                print(f"  [{context_name}] {lib} -> {status}")
                if target is None:
                    failures.append(
                        f"{binary}: unresolved dependency {lib} in "
                        f"{context_name} context (tried: "
                        + ", ".join(tried or ["<no usable rpath>"]) + ")")
                elif context_name == "host":
                    resolved[lib] = target
        imports = defaultdict(set)
        for ordinal, symbol in chained_imports(data):
            if 1 <= ordinal <= len(libs):
                imports[libs[ordinal - 1]].add(symbol)
        for dep in SYMBOL_CHECKED_DEPS:
            needed = imports.get("@rpath/" + dep, set())
            if not needed:
                continue
            target = resolved.get("@rpath/" + dep)
            if target is None:
                continue  # already reported as unresolved above
            missing = sorted(needed - dep_exports(target))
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
