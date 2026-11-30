"""Extract files from a Source/Source 2 VPK (version 2) archive set.

Usage: python3 -I vpk_extract.py DIR.vpk OUTDIR PATH [PATH ...]
PATH is the path inside the archive, for example scripts/items/items_game.txt.
"""
import os
import struct
import sys


def read_cstr(data, pos):
    end = data.index(b"\0", pos)
    return data[pos:end].decode("utf-8", "replace"), end + 1


def read_tree(dir_path):
    with open(dir_path, "rb") as f:
        head = f.read(28)
        sig, version, tree_size = struct.unpack("<III", head[:12])
        if sig != 0x55AA1234 or version != 2:
            raise SystemExit(f"unsupported VPK: sig={sig:#x} version={version}")
        tree = f.read(tree_size)
    header_size = 28
    entries = {}
    pos = 0
    while True:
        ext, pos = read_cstr(tree, pos)
        if not ext:
            break
        while True:
            path, pos = read_cstr(tree, pos)
            if not path:
                break
            while True:
                name, pos = read_cstr(tree, pos)
                if not name:
                    break
                _crc, preload, archive, offset, length, _term = struct.unpack("<IHHIIH", tree[pos:pos + 18])
                pos += 18
                preload_data = tree[pos:pos + preload]
                pos += preload
                full = (f"{path}/" if path.strip() else "") + f"{name}.{ext}"
                entries[full] = (archive, offset, length, preload_data)
    return entries, header_size + tree_size


def extract(dir_path, out_dir, wanted):
    if not dir_path.endswith("_dir.vpk"):
        raise SystemExit(f"error: {dir_path} is not a _dir.vpk file")
    os.makedirs(out_dir, exist_ok=True)
    entries, data_start = read_tree(dir_path)
    base = dir_path[: -len("_dir.vpk")]
    for path in wanted:
        if path not in entries:
            print(f"not found: {path}")
            continue
        archive, offset, length, preload = entries[path]
        if archive == 0x7FFF:
            with open(dir_path, "rb") as f:
                f.seek(data_start + offset)
                body = f.read(length)
        else:
            with open(f"{base}_{archive:03d}.vpk", "rb") as f:
                f.seek(offset)
                body = f.read(length)
        out = os.path.join(out_dir, path.replace("/", "_"))
        with open(out, "wb") as f:
            f.write(preload + body)
        print(f"{path} -> {out} ({len(preload) + len(body)} bytes)")


if __name__ == "__main__":
    if len(sys.argv) < 4:
        print(__doc__.strip().splitlines()[2], file=sys.stderr)
        sys.exit(2)
    extract(sys.argv[1], sys.argv[2], sys.argv[3:])
