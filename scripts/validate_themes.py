#!/usr/bin/env python3
"""Validate declarative PinePoints sprite packs using only the Python stdlib."""

import argparse
import json
import math
import re
import struct
import sys
import unicodedata
import zlib
from dataclasses import dataclass
from pathlib import Path


THEMES = Path(__file__).resolve().parents[1] / "Themes"
MANIFEST_LIMIT = 1024 * 1024
PNG_LIMIT = 512 * 1024
PNG_MAGIC = b"\x89PNG\r\n\x1a\n"
PACK_ID = re.compile(r"[a-z0-9](?:[a-z0-9-]{0,46}[a-z0-9])?")
# Allowed PNG depths by color type, and samples per pixel.
PNG_MODES = {0: ((1, 2, 4, 8, 16), 1), 2: ((8, 16), 3), 3: ((1, 2, 4, 8), 1),
             4: ((8, 16), 2), 6: ((8, 16), 4)}


class ValidationError(ValueError):
    """An actionable error in a sprite pack."""


@dataclass
class Pack:
    manifest: dict
    files: dict[str, Path]
    dimensions: dict[str, tuple[int, int]]


def resolve_inside(path, parent):
    resolved = path.resolve(strict=True)
    if resolved == parent or not resolved.is_relative_to(parent):
        raise ValidationError(f"{path.name!r} resolves outside {parent.name}/")
    return resolved


def read_limited(path, limit):
    if not path.is_file():
        raise ValidationError(f"{path.name!r} must be a regular file")
    if not 1 <= path.stat().st_size <= limit:
        raise ValidationError(f"{path.name!r} must be 1–{limit} bytes")
    with path.open("rb") as stream:
        data = stream.read(limit + 1)
    if not 1 <= len(data) <= limit:
        raise ValidationError(f"{path.name!r} must be 1–{limit} bytes")
    return data


def safe_filename(name):
    return (isinstance(name, str) and name.endswith(".png") and not name.startswith(".")
            and not any(part in name for part in ("/", "\\", "..", "\0"))
            and not re.search(r"[\ud800-\udfff]", name))


def check_number(value, low, high, label):
    if type(value) not in (int, float) or not low <= value <= high or not math.isfinite(value):
        raise ValidationError(f"{label} must be a finite number in [{low}, {high}]")


def check_point(value, label):
    if not isinstance(value, dict):
        raise ValidationError(f"{label} must be an object with x and y")
    check_number(value.get("x"), -2, 2, f"{label}.x")
    check_number(value.get("y"), -2, 1, f"{label}.y")


def text_value(value):
    return isinstance(value, str) and not re.search(r"[\ud800-\udfff]", value)


def referenced_assets(manifest, folder_id):
    if not isinstance(manifest, dict):
        raise ValidationError("pack.json must contain a JSON object")
    pack_id = manifest.get("id")
    if not isinstance(pack_id, str) or not PACK_ID.fullmatch(pack_id):
        raise ValidationError("id must be 1–48 lowercase ASCII letters, digits or interior hyphens")
    if pack_id == "pine-tree":
        raise ValidationError("id 'pine-tree' is reserved for the built-in sprite")
    if pack_id != folder_id:
        raise ValidationError(f"id {pack_id!r} must match its folder name {folder_id!r}")
    for field in ("name", "author"):
        value = manifest.get(field)
        if not text_value(value) or not value.strip() or len(value) > 40:
            raise ValidationError(f"{field} must be a non-empty string of at most 40 characters")
    for field in ("summary", "version", "license"):
        value = manifest.get(field)
        if value is not None and not text_value(value):
            raise ValidationError(f"{field} must be a string")
    if manifest.get("style") not in ("glass", "pixel"):
        raise ValidationError("style must be 'glass' or 'pixel'")

    pointer = manifest.get("pointer")
    if not isinstance(pointer, dict):
        raise ValidationError("pointer must be an object")
    check_number(pointer.get("height"), 16, 80, "pointer.height")
    check_number(pointer.get("hotspotX"), 0, 1, "pointer.hotspotX")
    check_point(pointer.get("accentCenter"), "pointer.accentCenter")
    if pointer.get("globeCenter") is not None:
        check_point(pointer["globeCenter"], "pointer.globeCenter")
    jewels = pointer.get("jewels")
    if jewels is not None:
        if not isinstance(jewels, list) or len(jewels) > 16:
            raise ValidationError("pointer.jewels must be an array of at most 16 jewels")
        for index, jewel in enumerate(jewels):
            label = f"pointer.jewels[{index}]"
            check_point(jewel, label)
            color = jewel.get("color")
            if not isinstance(color, list) or len(color) != 3:
                raise ValidationError(f"{label}.color must be an RGB array with 3 channels")
            for channel, value in enumerate(color):
                check_number(value, 0, 1, f"{label}.color[{channel}]")
    companion = pointer.get("miniCompanionUsesDefaultTree")
    if companion is not None and type(companion) is not bool:
        raise ValidationError("pointer.miniCompanionUsesDefaultTree must be a boolean")

    beams = manifest.get("beams")
    if beams is not None and not isinstance(beams, dict):
        raise ValidationError("beams must be an object")
    beams = beams or {}
    references = {}
    for label, filename in [("pointer.day", pointer.get("day")), ("pointer.night", pointer.get("night")),
                            *((f"beams.{key}", beams.get(key)) for key in ("candle", "star", "snow", "pine"))]:
        if filename is None and label != "pointer.day":
            continue
        if not safe_filename(filename):
            raise ValidationError(f"{label} must be a safe .png filename, got {filename!r}")
        references[filename] = label
    return references


def check_image_data(compressed, width, height, bits_per_pixel, interlaced):
    # Each scanline starts with a filter byte. For Adam7, size each pass separately.
    passes = ((0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4),
              (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)) if interlaced else ((0, 0, 1, 1),)
    scans = []
    for x, y, dx, dy in passes:
        if x < width and y < height:
            columns = (width - x + dx - 1) // dx
            rows = (height - y + dy - 1) // dy
            scans.append((rows, 1 + (columns * bits_per_pixel + 7) // 8))
    expected = sum(rows * stride for rows, stride in scans)
    decoder = zlib.decompressobj()
    try:
        pixels = decoder.decompress(b"".join(compressed), expected + 1)
    except zlib.error as exc:
        raise ValidationError(f"invalid PNG image data ({exc})") from None
    if len(pixels) != expected or not decoder.eof or decoder.unused_data:
        raise ValidationError("PNG image data does not match IHDR")
    offset = 0
    for rows, stride in scans:
        end = offset + rows * stride
        if any(value > 4 for value in pixels[offset:end:stride]):
            raise ValidationError("PNG image data has an invalid row filter")
        offset = end


def png_dimensions(path, *, require_alpha=True):
    data = read_limited(path, PNG_LIMIT)
    if not data.startswith(PNG_MAGIC):
        raise ValidationError("invalid PNG signature")

    offset = len(PNG_MAGIC)
    palette_size = 0
    transparent = False
    compressed = []
    ended = False
    previous = None
    while offset + 12 <= len(data):
        size, kind = struct.unpack_from(">I4s", data, offset)
        if not re.fullmatch(rb"[A-Za-z]{2}[A-Z][A-Za-z]", kind):
            raise ValidationError(f"invalid PNG chunk type {kind!r}")
        if kind[:1].isupper() and kind not in (b"IHDR", b"PLTE", b"IDAT", b"IEND"):
            raise ValidationError(f"unknown critical PNG chunk {kind!r}")
        end = offset + 12 + size
        if end > len(data):
            raise ValidationError(f"truncated PNG {kind!r} chunk")
        if zlib.crc32(data[offset + 4:end - 4]) != struct.unpack_from(">I", data, end - 4)[0]:
            raise ValidationError(f"invalid PNG {kind!r} checksum")
        payload = data[offset + 8:end - 4]
        if offset == len(PNG_MAGIC):
            if kind != b"IHDR" or size != 13:
                raise ValidationError("PNG must start with a valid IHDR chunk")
            width, height, depth, color, compression, filtering, interlace = struct.unpack(">IIBBBBB", payload)
            if not (1 <= width <= 512 and 1 <= height <= 512):
                raise ValidationError("PNG dimensions must be 1–512 pixels on each axis")
            if (color not in PNG_MODES or depth not in PNG_MODES[color][0]
                    or compression or filtering or interlace not in (0, 1)):
                raise ValidationError("invalid PNG IHDR color mode or encoding")
        elif kind == b"IHDR":
            raise ValidationError("PNG contains more than one IHDR")
        elif kind == b"PLTE":
            if color in (0, 4) or palette_size or compressed or transparent or not 3 <= size <= 768 or size % 3:
                raise ValidationError("invalid PNG palette")
            palette_size = size // 3
            if color == 3 and palette_size > 2 ** depth:
                raise ValidationError("PNG palette exceeds indexed color depth")
        elif kind == b"tRNS":
            valid = (color == 3 and 1 <= size <= palette_size) or (color == 0 and size == 2) or (color == 2 and size == 6)
            if transparent or compressed or not valid:
                raise ValidationError("invalid PNG transparency (tRNS)")
            transparent = True
        elif kind == b"IDAT":
            if compressed and previous != b"IDAT":
                raise ValidationError("PNG IDAT chunks must be consecutive")
            compressed.append(payload)
        elif kind == b"IEND":
            if size or end != len(data):
                raise ValidationError("invalid PNG IEND chunk or trailing data")
            ended = True
            break
        offset, previous = end, kind

    if not ended or not compressed:
        raise ValidationError("PNG must contain IDAT image data and an IEND chunk")
    if color == 3 and not palette_size:
        raise ValidationError("indexed PNG must contain a PLTE palette")
    if require_alpha and not (color in (4, 6) or (color == 3 and transparent)):
        raise ValidationError("PNG must support alpha (RGBA, grayscale alpha, or indexed with tRNS)")
    check_image_data(compressed, width, height, depth * PNG_MODES[color][1], interlace)
    return width, height


def invalid_constant(value):
    raise ValidationError(f"pack.json contains invalid JSON number {value}")


def unique_object(pairs):
    obj = {}
    for key, value in pairs:
        if key in obj:
            raise ValidationError(f"pack.json contains duplicate key {key!r}")
        obj[key] = value
    return obj


def load_pack(folder, themes_root):
    directory = resolve_inside(folder, themes_root)
    manifest_path = resolve_inside(directory / "pack.json", directory)
    content = read_limited(manifest_path, MANIFEST_LIMIT)
    try:
        manifest = json.loads(content.decode("utf-8"), parse_constant=invalid_constant,
                              object_pairs_hook=unique_object)
    except UnicodeDecodeError:
        raise ValidationError("pack.json must be valid UTF-8") from None
    except json.JSONDecodeError as exc:
        raise ValidationError(f"pack.json line {exc.lineno}, column {exc.colno}: {exc.msg}") from None
    references = referenced_assets(manifest, folder.name)
    files = {"pack.json": manifest_path}
    dimensions = {}
    mac_names = {}
    for child in sorted(directory.iterdir()):
        if child.name == "pack.json":
            continue
        if not safe_filename(child.name):
            raise ValidationError(f"unexpected entry {child.name!r}; a pack may contain only pack.json and .png files")
        # Linux CI can see names that would collide when the ZIP is unpacked on a Mac.
        key = unicodedata.normalize("NFD", child.name).casefold()
        if key in mac_names:
            raise ValidationError(f"{child.name!r} and {mac_names[key]!r} collide on case-insensitive macOS volumes")
        mac_names[key] = child.name
        try:
            path = resolve_inside(child, directory)
            dimensions[child.name] = png_dimensions(path, require_alpha=child.name in references)
        except (OSError, ValidationError) as exc:
            raise ValidationError(f"{child.name!r}: {exc}") from None
        files[child.name] = path
    for filename, label in references.items():
        if filename not in dimensions:
            raise ValidationError(f"{label} references missing file {filename!r}")
    return Pack(manifest, files, dimensions)


def validate_themes(themes=THEMES):
    """Print per-pack results and return (validated packs, all passed)."""
    try:
        root = themes.resolve(strict=True)
        entries = sorted(root.iterdir())
    except (OSError, RuntimeError) as exc:
        print(f"FAIL {themes}: {exc}", file=sys.stderr)
        return [], False

    packs = []
    passed = True
    for entry in entries:
        if entry.name == "README.md" or entry.name.startswith("."):
            continue
        try:
            if not entry.is_symlink() and not entry.is_dir():
                continue
            if entry.is_symlink() and not resolve_inside(entry, root).is_dir():
                raise ValidationError("pack symlink must point to a directory within Themes/")
            packs.append(load_pack(entry, root))
        except (OSError, ValueError, RuntimeError) as exc:
            print(f"FAIL {entry.name!r}: {exc}", file=sys.stderr)
            passed = False
        else:
            print(f"PASS {entry.name}")

    if passed:
        print(f"Validated {len(packs)} sprite pack(s).")
    return packs, passed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--themes-dir", type=Path, default=THEMES, help="theme pack directory (default: repository Themes/)")
    args = parser.parse_args()
    _, passed = validate_themes(args.themes_dir)
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
