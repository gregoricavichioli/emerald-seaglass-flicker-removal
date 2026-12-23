#!/usr/bin/env python3
"""Build the battle flicker patch for the exact Seaglass v3.0 ROM."""
import argparse
import hashlib
from pathlib import Path
import struct
import subprocess
import tempfile
import zlib

SOURCE_SHA256 = "6098296dca53655bb51493658d74ba206abe6bacbbe60db8d4f497367926809f"
ENTRY_OFFSET = 0x1E2C34
ENTRY_BYTES = bytes.fromhex("004b184701000009")  # ldr r3, [pc]; bx r3; .word 0x09000001
ASSEMBLY = Path(__file__).with_name("seaglass-battle-flicker.s")
PATCH_VERSIONS = (1, 2, 3, 4, 6, 7, 8)
# Graphics copies used by the battle sprite sheet loader, health panels, and
# deferred sprite uploads. The wrappers redirect them only during a staged rebuild.
SPRITE_CPU_SET_CALLS = (
    0x004176, 0x005456, 0x07A6FE, 0x07AD64, 0x07AD76, 0x07AE62, 0x07AE9E,
    0x07C188, 0x07C1A8, 0x07C1D6, 0x07C1E2, 0x07C212, 0x07C230, 0x07C4E2,
    0x07C52E, 0x07CCDE, 0x07CD5C, 0x07CDA6, 0x07CDCC,
)
SPRITE_CPU_FAST_SET_CALLS = (0x005470,)
# The status badge and the two HP bar tiles it replaces in doubles or on the foe's side.
STATUS_ICON_CPU_SET_CALLS = (0x07C3AC, 0x07C414, 0x07C42C)


def assemble(source=ASSEMBLY, *, stage_opening=False, stage_uncached_turns=False):
    with tempfile.TemporaryDirectory() as directory:
        obj = Path(directory) / "patch.o"
        command = ["clang", "--target=armv4t-none-eabi"]
        if stage_opening:
            command.append("-Wa,-defsym,STAGE_OPENING=1")
        if stage_uncached_turns:
            command.append("-Wa,-defsym,STAGE_UNCACHED_TURNS=1")
        subprocess.run(command + ["-c", str(source), "-o", str(obj)], check=True)
        elf = obj.read_bytes()
    if elf[:6] != b"\x7fELF\x01\x01":
        raise ValueError("Expected a 32-bit little-endian ELF file from clang")
    table = struct.unpack_from("<I", elf, 32)[0]
    entry_size, count, names_index = struct.unpack_from("<HHH", elf, 46)
    sections = [struct.unpack_from("<10I", elf, table + i * entry_size) for i in range(count)]
    names_offset = sections[names_index][4]
    payload = None
    for section in sections:
        name = elf[names_offset + section[0]:].split(b"\0", 1)[0]
        if name == b".rel.text":
            raise ValueError("Patch assembly must contain no unresolved text relocations")
        if name == b".text":
            offset, size = section[4:6]
            payload = elf[offset:offset + size]
    if not payload:
        raise ValueError("No patch code in the ELF .text section")
    return payload


def bps_number(value):
    encoded = bytearray()
    while value >= 128:
        encoded.append(value & 127)
        value = (value >> 7) - 1
    encoded.append(value | 128)
    return encoded


def thumb_bl(caller, callee):
    displacement = callee - (caller + 4)
    if displacement & 1 or not -(1 << 22) <= displacement < (1 << 22):
        raise ValueError("Thumb call target is out of range")
    return struct.pack(
        "<HH", 0xF000 | (displacement >> 12 & 0x7FF), 0xF800 | (displacement >> 1 & 0x7FF)
    )


def opening_staging_edits(source, *, stage_status_icons=False):
    cpu_set_calls = SPRITE_CPU_SET_CALLS
    if stage_status_icons:
        cpu_set_calls += STATUS_ICON_CPU_SET_CALLS
    edits = []
    for slot, entry, original, calls in (
        (0xD0, 0x09000003, 0x366DA0, cpu_set_calls),
        (0xDC, 0x09000005, 0x366D9C, SPRITE_CPU_FAST_SET_CALLS),
    ):
        # These two stubs occupy verified padding before the cartridge's boot
        # routine. Each saves r3 before jumping to the corresponding entry.
        if source[slot:slot + 12] != bytes(12):
            raise ValueError(f"Expected empty stub space at {slot:#x}")
        stub = bytes.fromhex("08b4014b1847c046")
        edits.append((slot, stub + struct.pack("<I", entry)))
        for caller in calls:
            if source[caller:caller + 4] != thumb_bl(caller, original):
                raise ValueError(f"Expected graphics copy call at {caller:#x}")
            edits.append((caller, thumb_bl(caller, slot)))
    return edits


def make_bps(source, payload, *, stage_opening=False, stage_status_icons=False):
    edits = [(ENTRY_OFFSET, ENTRY_BYTES)]
    if stage_opening:
        edits.extend(opening_staging_edits(source, stage_status_icons=stage_status_icons))

    bps = bytearray(b"BPS1")
    for value in (len(source), len(source) + len(payload), 0):
        bps += bps_number(value)
    target = bytearray(source)
    cursor = 0
    for offset, replacement in sorted(edits):
        if offset > cursor:
            bps += bps_number((offset - cursor - 1) << 2)
        bps += bps_number(((len(replacement) - 1) << 2) | 1)
        bps += replacement
        cursor = offset + len(replacement)
        target[offset:cursor] = replacement
    bps += bps_number((len(source) - cursor - 1) << 2)
    bps += bps_number(((len(payload) - 1) << 2) | 1)
    bps += payload
    target += payload
    bps += struct.pack("<II", zlib.crc32(source), zlib.crc32(target))
    bps += struct.pack("<I", zlib.crc32(bps))
    return bps, target


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("patch", type=Path)
    parser.add_argument("--rom-output", type=Path)
    parser.add_argument("--assembly", type=Path)
    parser.add_argument(
        "--version", type=int, choices=PATCH_VERSIONS,
        help="Patch version to build (default: 8)",
    )
    # Retain the flags used in earlier build commands.
    for flag, version in (
        ("--stage-opening", 6),
        ("--stage-uncached-turns", 7),
        ("--stage-status-icons", 8),
    ):
        parser.add_argument(
            flag, dest="previous_versions", action="append_const", const=version,
            help=argparse.SUPPRESS,
        )
    args = parser.parse_args()
    version = args.version or max(args.previous_versions or [8])
    source = args.source.read_bytes()
    if hashlib.sha256(source).hexdigest() != SOURCE_SHA256:
        parser.error("The input does not match the expected Emerald Seaglass v3.0 ROM")
    assembly = ASSEMBLY
    if version <= 3:
        assembly = ASSEMBLY.with_name(f"seaglass-turn-end-v{version}.s")

    stage_opening = version >= 6
    payload = assemble(
        args.assembly or assembly,
        stage_opening=stage_opening,
        stage_uncached_turns=version >= 7,
    )
    patch, target = make_bps(
        source,
        payload,
        stage_opening=stage_opening,
        stage_status_icons=version >= 8,
    )
    with args.patch.open("xb") as output:
        output.write(patch)
    if args.rom_output:
        with args.rom_output.open("xb") as output:
            output.write(target)


if __name__ == "__main__":
    main()
