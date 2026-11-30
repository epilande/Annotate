#!/usr/bin/env python3
"""Fails when a built Annotate.app is missing a type its Shortcuts actions need.

Xcode writes every App Intents type the app declares into
Contents/Resources/Metadata.appintents/extract.actionsdata, by mangled name. When Shortcuts runs
an action, the app looks the type up by that name at runtime. If the compiler dropped the type,
the lookup fails and Shortcuts reports ActionNotFound. Optimized builds can drop types that
nothing in the app names (see AnnotateIntents.swift), and Debug builds never do, so run this on
a Release build or archive.

The check reads the type descriptors in each slice's __TEXT,__swift5_types section, the same
records the runtime searches, so it works on stripped binaries too.

Usage: check_app_intents_types.py path/to/Annotate.app
"""

import json
import plistlib
import struct
import subprocess
import sys
from pathlib import Path

USAGE = "usage: check_app_intents_types.py path/to/Annotate.app"

FAT_MAGICS = {0xCAFEBABE: ">I", 0xCAFEBABF: ">Q"}  # FAT_MAGIC, FAT_MAGIC_64
MH_MAGIC_64 = 0xFEEDFACF
LC_SEGMENT_64 = 0x19
CPU_TYPES = {0x01000007: "x86_64", 0x0100000C: "arm64"}

# Context descriptor kinds (swift/ABI/MetadataValues.h).
KIND_MODULE = 0
KIND_CLASS, KIND_STRUCT, KIND_ENUM = 16, 17, 18
NOMINAL_KINDS = {KIND_CLASS, KIND_STRUCT, KIND_ENUM}


def slices(data):
    """Yields (arch, offset) for each Mach-O image in a thin or universal binary."""
    (magic,) = struct.unpack_from(">I", data, 0)
    if magic in FAT_MAGICS:
        (count,) = struct.unpack_from(">I", data, 4)
        offset_format = FAT_MAGICS[magic]
        entry_size = 20 if magic == 0xCAFEBABE else 32
        for index in range(count):
            base = 8 + index * entry_size
            (cpu,) = struct.unpack_from(">i", data, base)
            (offset,) = struct.unpack_from(offset_format, data, base + 8)
            yield CPU_TYPES.get(cpu & 0xFFFFFFFF, hex(cpu)), offset
        return
    (cpu,) = struct.unpack_from("<i", data, 4)
    yield CPU_TYPES.get(cpu & 0xFFFFFFFF, hex(cpu)), 0


class Image:
    """One 64-bit little-endian Mach-O image inside the file."""

    def __init__(self, data, offset):
        self.data = data
        self.offset = offset
        magic, _, _, _, ncmds, _, _, _ = struct.unpack_from("<IiiIIIII", data, offset)
        if magic != MH_MAGIC_64:
            raise ValueError(f"not a 64-bit Mach-O image (magic {magic:#x})")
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

    def context_name(self, descriptor, depth=0):
        """The dotted name of a context, like Annotate.SetColorIntent, or None if it isn't a
        chain of modules and nominal types in this image."""
        if depth > 16:
            return None
        kind = self.uint32(descriptor) & 0x1F
        if kind not in NOMINAL_KINDS and kind != KIND_MODULE:
            return None
        name = self.c_string(self.relative(descriptor + 8))
        if kind == KIND_MODULE:
            return name
        parent_field = descriptor + 4
        parent_offset = self.int32(parent_field)
        if parent_offset == 0 or parent_offset & 1:  # no parent, or one in another image
            return None
        parent = self.context_name(parent_field + parent_offset, depth + 1)
        return f"{parent}.{name}" if parent else None

    def type_names(self):
        """Names of the nominal types listed in __TEXT,__swift5_types."""
        section = self.sections.get(("__TEXT", "__swift5_types"))
        if section is None:
            return set()
        address, size = section
        names = set()
        for entry in range(address, address + size, 4):
            offset = self.int32(entry)
            if offset & 0x3:  # an indirect record points into another image
                continue
            name = self.context_name(entry + offset)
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


def demangle(mangled_names):
    output = subprocess.run(
        ["xcrun", "swift-demangle", "--compact", *[f"$s{name}" for name in mangled_names]],
        check=True,
        capture_output=True,
        text=True,
    ).stdout.splitlines()
    if len(output) != len(mangled_names):
        sys.exit(f"error: swift-demangle returned {len(output)} names for {len(mangled_names)}")
    return dict(zip(mangled_names, output))


def main():
    if len(sys.argv) != 2:
        sys.exit(USAGE)
    app = Path(sys.argv[1])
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
    expected = demangle(wanted)

    failed = False
    for binary in binaries:
        data = binary.read_bytes()
        for arch, offset in slices(data):
            present = Image(data, offset).type_names()
            missing = [expected[name] for name in wanted if expected[name] not in present]
            if missing:
                failed = True
                print(f"error: {binary.name} ({arch}) is missing {len(missing)} of {len(wanted)} App Intents types:")
                for name in missing:
                    print(f"  {name}")
            else:
                print(f"{binary.name} ({arch}): all {len(wanted)} App Intents types present")
    if failed:
        print(
            "Shortcuts can't run an action whose type is missing (ActionNotFound). "
            "List AppIntent itself in the type's conformances; see AnnotateIntents.swift."
        )
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
