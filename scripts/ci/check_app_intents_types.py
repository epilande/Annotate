#!/usr/bin/env python3
"""Fails when a built Annotate.app is missing a type its Shortcuts actions need.

Xcode writes every App Intents type the app declares into
Contents/Resources/Metadata.appintents/extract.actionsdata, by mangled name. When Shortcuts runs
an action, the app looks the type up by that name at runtime. If the compiler dropped the type,
the lookup fails and Shortcuts reports ActionNotFound. Optimized builds can drop types that
nothing in the app names (see AnnotateIntents.swift), and Debug builds never do, so run this on
a Release build or archive.

The check reads the type descriptors in each slice's __TEXT,__swift5_types section, the same
records the runtime searches, so it works on stripped binaries too. It compares types by
canonical mangled name (swift-demangle --remangle-new), which keeps the kind, so an enum doesn't
stand in for a struct of the same name. Each slice's architecture comes from its own Mach-O
header, not the universal header, and --require-arch fails a binary that lacks that slice.

Usage: check_app_intents_types.py [--require-arch ARCH]... path/to/Annotate.app
Self-test: scripts/ci/check_app_intents_types_test.sh
"""

import argparse
import json
import plistlib
import struct
import subprocess
import sys
from pathlib import Path

FAT_MAGICS = {0xCAFEBABE: ">I", 0xCAFEBABF: ">Q"}  # FAT_MAGIC, FAT_MAGIC_64
MH_MAGIC_64 = 0xFEEDFACF
LC_SEGMENT_64 = 0x19
CPU_TYPE_X86_64, CPU_TYPE_ARM64 = 0x01000007, 0x0100000C
CPU_SUBTYPE_X86_64_H, CPU_SUBTYPE_ARM64E = 8, 2

# Context descriptor kinds (swift/ABI/MetadataValues.h).
KIND_MODULE = 0
# The mangling suffix for each nominal kind.
NOMINAL_KINDS = {16: "C", 17: "V", 18: "O"}  # class, struct, enum


def slice_offsets(data):
    """Offsets of the Mach-O images in a thin or universal binary."""
    (magic,) = struct.unpack_from(">I", data, 0)
    if magic not in FAT_MAGICS:
        return [0]
    (count,) = struct.unpack_from(">I", data, 4)
    offset_format = FAT_MAGICS[magic]
    entry_size = 20 if magic == 0xCAFEBABE else 32
    return [struct.unpack_from(offset_format, data, 8 + index * entry_size + 8)[0] for index in range(count)]


def arch_name(cputype, cpusubtype):
    subtype = cpusubtype & 0xFF
    if cputype == CPU_TYPE_ARM64:
        return "arm64e" if subtype == CPU_SUBTYPE_ARM64E else "arm64"
    if cputype == CPU_TYPE_X86_64:
        return "x86_64h" if subtype == CPU_SUBTYPE_X86_64_H else "x86_64"
    return f"cputype {cputype:#x}"


class Image:
    """One 64-bit little-endian Mach-O image inside the file."""

    def __init__(self, data, offset):
        self.data = data
        self.offset = offset
        magic, cputype, cpusubtype, _, ncmds, _, _, _ = struct.unpack_from("<IIIIIIII", data, offset)
        if magic != MH_MAGIC_64:
            raise ValueError(f"not a 64-bit Mach-O image (magic {magic:#x})")
        self.arch = arch_name(cputype, cpusubtype)
        self.segments = []
        self.sections = {}
        cursor = offset + 32
        for _ in range(ncmds):
            cmd, cmdsize = struct.unpack_from("<II", data, cursor)
            if cmd == LC_SEGMENT_64:
                _, vmaddr, vmsize, fileoff, filesize, _, _, nsects, _ = struct.unpack_from(
                    "<16sQQQQiiII", data, cursor + 8
                )
                self.segments.append((vmaddr, vmsize, fileoff, filesize))
                for index in range(nsects):
                    base = cursor + 72 + index * 80
                    sectname, sect_segname, addr, size = struct.unpack_from("<16s16sQQ", data, base)
                    key = (sect_segname.rstrip(b"\0").decode(), sectname.rstrip(b"\0").decode())
                    self.sections[key] = (addr, size)
            cursor += cmdsize

    def file_offset(self, address):
        for vmaddr, vmsize, fileoff, filesize in self.segments:
            if vmaddr <= address < vmaddr + min(vmsize, filesize):
                return self.offset + fileoff + (address - vmaddr)
        raise ValueError(f"address {address:#x} is outside the image")

    def int32(self, address):
        return struct.unpack_from("<i", self.data, self.file_offset(address))[0]

    def uint32(self, address):
        return struct.unpack_from("<I", self.data, self.file_offset(address))[0]

    def relative(self, address):
        return address + self.int32(address)

    def c_string(self, address):
        start = self.file_offset(address)
        return self.data[start : self.data.index(b"\0", start)].decode()

    def mangled_context(self, descriptor, depth=0):
        """The mangled name of a context without word substitutions, like
        8Annotate14SetColorIntentV, or None if it isn't a chain of modules and nominal types in
        this image. canonical() turns it into the form the compiler writes."""
        if depth > 16:
            return None
        kind = self.uint32(descriptor) & 0x1F
        if kind not in NOMINAL_KINDS and kind != KIND_MODULE:
            return None
        name = self.c_string(self.relative(descriptor + 8))
        if not name.isascii() or not name.replace("_", "a").isalnum():
            return None  # would need Punycode; such a type is reported missing
        identifier = f"{len(name)}{name}"
        if kind == KIND_MODULE:
            return identifier
        parent_field = descriptor + 4
        parent_offset = self.int32(parent_field)
        if parent_offset == 0 or parent_offset & 1:  # no parent, or one in another image
            return None
        parent = self.mangled_context(parent_field + parent_offset, depth + 1)
        return f"{parent}{identifier}{NOMINAL_KINDS[kind]}" if parent else None

    def type_names(self):
        """Mangled names of the nominal types listed in __TEXT,__swift5_types."""
        section = self.sections.get(("__TEXT", "__swift5_types"))
        if section is None:
            return set()
        address, size = section
        names = set()
        for entry in range(address, address + size, 4):
            offset = self.int32(entry)
            if offset & 0x3:  # an indirect record points into another image
                continue
            name = self.mangled_context(entry + offset)
            if name:
                names.add(name)
        return names


def mangled_type_names(value):
    """Every mangledTypeName in the extracted metadata, wherever it sits."""
    if isinstance(value, dict):
        for key, child in value.items():
            if key == "mangledTypeName" and isinstance(child, str):
                yield child
            else:
                yield from mangled_type_names(child)
    elif isinstance(value, list):
        for child in value:
            yield from mangled_type_names(child)


def swift_demangle(option, mangled_names):
    """Runs swift-demangle with option on each name, returning {name: output line}."""
    names = sorted(set(mangled_names))
    if not names:
        return {}
    result = subprocess.run(
        ["xcrun", "swift-demangle", option, *[f"$s{name}" for name in names]],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        sys.exit(f"error: swift-demangle {option} failed: {result.stderr.strip()}")
    output = result.stdout.splitlines()
    if len(output) != len(names):
        sys.exit(f"error: swift-demangle {option} returned {len(output)} lines for {len(names)} names")
    return dict(zip(names, output))


def canonical(mangled_names):
    """{name: canonical mangled name}, so spellings of the same type compare equal."""
    return {name: line.removeprefix("$s") for name, line in swift_demangle("--remangle-new", mangled_names).items()}


def main():
    parser = argparse.ArgumentParser(description="Check a built app keeps every App Intents type.")
    parser.add_argument("app", type=Path, help="path to Annotate.app")
    parser.add_argument(
        "--require-arch",
        action="append",
        default=[],
        metavar="ARCH",
        help="fail unless every binary has this slice (repeatable), e.g. arm64, x86_64",
    )
    args = parser.parse_args()
    app = args.app
    metadata = app / "Contents/Resources/Metadata.appintents/extract.actionsdata"
    if not metadata.is_file():
        sys.exit(f"error: {metadata} not found. Did ExtractAppIntentsMetadata run?")
    with open(app / "Contents/Info.plist", "rb") as info:
        executable = app / "Contents/MacOS" / plistlib.load(info)["CFBundleExecutable"]
    # Debug builds put the app's code in a dylib next to a stub executable.
    debug_dylib = executable.with_name(executable.name + ".debug.dylib")
    binaries = [debug_dylib] if debug_dylib.is_file() else [executable]

    wanted = sorted(set(mangled_type_names(json.loads(metadata.read_text()))))
    if not wanted:
        sys.exit(f"error: no mangledTypeName in {metadata}")
    expected = canonical(wanted)
    readable = swift_demangle("--compact", wanted)

    failed = missing_types = False
    for binary in binaries:
        data = binary.read_bytes()
        try:
            images = [Image(data, offset) for offset in slice_offsets(data)]
        except (ValueError, struct.error) as error:
            failed = True
            print(f"error: {binary.name} isn't a readable Mach-O binary: {error}")
            continue
        archs = [image.arch for image in images]
        if not images:
            failed = True
            print(f"error: {binary.name} has no Mach-O slices")
            continue
        for arch in args.require_arch:
            if arch not in archs:
                failed = True
                print(f"error: {binary.name} has no {arch} slice (has {', '.join(archs)})")
        for image in images:
            present = set(canonical(image.type_names()).values())
            missing = [name for name in wanted if expected[name] not in present]
            if missing:
                failed = missing_types = True
                print(
                    f"error: {binary.name} ({image.arch}) is missing {len(missing)} of {len(wanted)} App Intents types:"
                )
                for name in missing:
                    print(f"  {readable[name]} ({name})")
            else:
                print(f"{binary.name} ({image.arch}): all {len(wanted)} App Intents types present")
    if missing_types:
        print(
            "Shortcuts can't run an action whose type is missing (ActionNotFound). "
            "List AppIntent itself in the type's conformances; see AnnotateIntents.swift."
        )
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
