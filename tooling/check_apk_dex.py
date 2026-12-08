#!/usr/bin/env python3
"""Check DEX structure and class definitions in the actual APK output."""

import argparse
from pathlib import Path
import re
import struct
import zipfile


class ApkDexError(ValueError):
    pass


def dex_classes(data: bytes) -> set[str]:
    """Read class_def -> type_id -> string_id for standard little-endian DEX files."""
    if (len(data) < 112 or not re.fullmatch(rb"dex\n[0-9]{3}\x00", data[:8])
            or struct.unpack_from("<III", data, 32) != (len(data), 112, 0x12345678)):
        raise ApkDexError("Invalid or unsupported DEX header")

    def table(offset: int, width: int) -> tuple[int, int]:
        count, start = struct.unpack_from("<II", data, offset)
        if count and (start < 112 or start + count * width > len(data)):
            raise ApkDexError("DEX table extends outside the file")
        return count, start

    strings, string_ids = table(56, 4)
    types, type_ids = table(64, 4)
    classes, class_defs = table(96, 32)
    result = set()
    for i in range(classes):
        type_id = struct.unpack_from("<I", data, class_defs + i * 32)[0]
        if type_id >= types:
            raise ApkDexError("Invalid DEX class type index")
        string_id = struct.unpack_from("<I", data, type_ids + type_id * 4)[0]
        if string_id >= strings:
            raise ApkDexError("Invalid DEX descriptor string index")
        pos = struct.unpack_from("<I", data, string_ids + string_id * 4)[0]
        # A string_data_item starts with its UTF-16 length encoded as ULEB128.
        for _ in range(5):
            if pos >= len(data):
                raise ApkDexError("Truncated DEX descriptor")
            byte = data[pos]
            pos += 1
            if byte < 128:
                break
        else:
            raise ApkDexError("Invalid DEX descriptor length")
        try:
            end = data.index(0, pos)
        except ValueError as error:
            raise ApkDexError("Unterminated DEX descriptor") from error
        # Class names may use MUTF-8; their exact spelling is not required here.
        result.add(data[pos:end].decode("ascii", errors="replace"))
    return result


def check_apk_dex(path: Path) -> None:
    defined = set()
    try:
        with zipfile.ZipFile(path) as apk:
            dex_files = [name for name in apk.namelist() if re.fullmatch(r"classes(?:[2-9]|[1-9][0-9]+)?\.dex", name)]
            if not dex_files:
                raise ApkDexError("APK contains no classes*.dex")
            for name in dex_files:
                defined.update(dex_classes(apk.read(name)))
    except (OSError, zipfile.BadZipFile) as error:
        raise ApkDexError(f"Cannot inspect APK: {error}") from error
    if not defined:
        raise ApkDexError("APK contains no class definitions")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    args = parser.parse_args()
    try:
        check_apk_dex(args.apk)
    except ApkDexError as error:
        parser.exit(1, f"APK DEX check failed: {error}\n")
    print("APK DEX structures valid")


if __name__ == "__main__":
    main()
