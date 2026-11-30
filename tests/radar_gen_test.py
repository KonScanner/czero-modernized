"""Offline test of the pure functions of tools/gen_radar.py (synthetic input, needs NumPy).

A plain script (no pytest). The last line is TEST PASSED or TEST FAILED (n).
"""

import struct
import sys
import tempfile
import zlib
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))
import gen_radar as gr

fails = 0


def check(name: str, ok: bool, detail: str = "") -> None:
    global fails
    fails += not ok
    print(f"{'PASS' if ok else 'FAIL'}: {name}" + (f" ({detail})" if detail and not ok else ""))


def test_parse_entities() -> None:
    text = '{\n"classname" "worldspawn"\n"wad" "a.wad"\n}\n{\n"classname" "func_bomb_target"\n"model" "*3"\n}\n'
    ents = gr.parse_entities(text)
    check("parse_entities: two entities", len(ents) == 2)
    check("parse_entities: keys and values", ents[1] == {"classname": "func_bomb_target", "model": "*3"}, str(ents))
    check("parse_entities: an unclosed string is ignored", gr.parse_entities('{ "a" "b"\n"c') == [])


def test_inside_polygon() -> None:
    square = np.array([[0.0, 0.0], [10.0, 0.0], [10.0, 10.0], [0.0, 10.0]])
    x = np.array([5.0, 15.0, -1.0, 10.0])
    y = np.array([5.0, 5.0, 5.0, 10.0])
    want = [True, False, False, True]
    check("inside_polygon: counter-clockwise", gr.inside_polygon(square, x, y).tolist() == want)
    check("inside_polygon: clockwise", gr.inside_polygon(square[::-1], x, y).tolist() == want)


def test_morphology() -> None:
    a = np.arange(9, dtype=np.float32).reshape(3, 3)
    s = gr.shift(a, 1, 0, -1.0)
    check("shift: one row down, fill at the top", s[0].tolist() == [-1.0] * 3 and s[1].tolist() == a[0].tolist())
    s = gr.shift(a, 0, -1, -1.0)
    check("shift: one column left, fill at the right", s[:, 2].tolist() == [-1.0] * 3 and s[:, 0].tolist() == a[:, 1].tolist())

    mask = np.zeros((7, 7), dtype=bool)
    mask[1:6, 1:6] = True
    inner = gr.erode(mask)
    check("erode: a 5x5 block becomes 3x3", int(inner.sum()) == 9 and bool(inner[2:5, 2:5].all()))
    check("dilate: a 3x3 block becomes 5x5", int(gr.dilate(inner).sum()) == 25)
    check("erode at the image edge removes the border", int(gr.erode(np.ones((4, 4), dtype=bool)).sum()) == 4)


def test_label_runs() -> None:
    mask = np.zeros((6, 8), dtype=bool)
    mask[0:2, 0:3] = True       # one part
    mask[3:5, 5:8] = True       # a second part
    mask[2, 2] = True           # joins nothing: (2,2) touches (1,2) above, so part 1 grows
    mask[5, 0] = True           # a third part (single pixel)
    labels, count = gr.label_runs(mask)
    check("label_runs: three parts", count == 3, str(count))
    check("label_runs: the pixel under a part joins it", labels[2, 2] == labels[0, 0] != 0)
    check("label_runs: parts have different labels", len({int(labels[0, 0]), int(labels[3, 5]), int(labels[5, 0])}) == 3)
    check("label_runs: background is 0", int(labels[0, 7]) == 0)
    diag = np.zeros((2, 2), dtype=bool)
    diag[0, 0] = diag[1, 1] = True
    check("label_runs: diagonal pixels are two parts (4-neighbour)", gr.label_runs(diag)[1] == 2)
    check("label_runs: an empty mask", gr.label_runs(np.zeros((3, 3), dtype=bool))[1] == 0)


def test_find_splits() -> None:
    cells = np.arange(100, dtype=np.int64)
    key = np.concatenate([cells, cells])
    z = np.concatenate([np.zeros(100), np.full(100, 200.0)])
    log: list[str] = []
    splits = gr.find_splits(key, z, -np.inf, np.inf, log, depth=0)
    check("find_splits: two floors above each other give one split between them",
          len(splits) == 1 and 0.0 < splits[0] <= 200.0, str(splits))
    flat = gr.find_splits(cells, np.zeros(100), -np.inf, np.inf, [], depth=0)
    check("find_splits: one floor gives no split", flat == [])
    few = np.concatenate([np.arange(100, dtype=np.int64), np.arange(3, dtype=np.int64)])
    zf = np.concatenate([np.zeros(100), np.full(3, 200.0)])
    check("find_splits: a small overlap gives no split", gr.find_splits(few, zf, -np.inf, np.inf, [], depth=0) == [])
    check("find_splits: no points", gr.find_splits(cells[:0], z[:0], -np.inf, np.inf, [], depth=0) == [])


def test_sites() -> None:
    check("place_letter: BombsiteA", gr.place_letter("BombsiteA") == "A")
    check("place_letter: site_b", gr.place_letter("site_b") == "B")
    check("place_letter: Bomb C", gr.place_letter("Bomb C") == "C")
    check("place_letter: a place with no letter", gr.place_letter("Middle") == "")

    def box(x: float, y: float = 0.0) -> gr.Box:
        return np.array([x, y, 0.0]), np.array([x + 10.0, y + 10.0, 10.0])

    groups = gr.group_boxes([box(0), box(1000), box(20), box(5000), box(5100)], ["A", "A", "", "", ""])
    sizes = sorted((g[0], len(g[1])) for g in groups)
    check("group_boxes: same letter joins, a near brush joins, a far brush starts a group",
          sizes == [("", 1), ("A", 3)] or sizes == [("", 2), ("A", 3)], str(sizes))
    far = gr.group_boxes([box(0), box(5000)], ["", ""])
    check("group_boxes: two far brushes with no letter are two groups", len(far) == 2)
    check("box_gap: touching boxes", gr.box_gap(box(0), box(10)) == 0.0)
    check("box_gap: 90 units apart", abs(gr.box_gap(box(0), box(100)) - 90.0) < 1e-9)


def test_png_and_rad() -> None:
    rgba = np.zeros((4, 5, 4), dtype=np.uint8)
    rgba[..., 0] = np.arange(20, dtype=np.uint8).reshape(4, 5) * 12
    rgba[..., 3] = 255
    with tempfile.TemporaryDirectory() as t:
        path = Path(t) / "a.png"
        gr.write_png(path, rgba)
        check("read_png reads what write_png wrote", np.array_equal(gr.read_png(path), rgba))

        # A PNG with the Sub filter (type 1) and a filter type that does not exist.
        def png(raw: bytes) -> bytes:
            def chunk(kind: bytes, body: bytes) -> bytes:
                return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))

            return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 2, 1, 8, 6, 0, 0, 0))
                    + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))

        sub = path.with_name("sub.png")
        sub.write_bytes(png(b"\x01" + bytes([10, 20, 30, 40, 1, 1, 1, 1])))
        got = gr.read_png(sub)
        check("read_png: Sub filter", got.tolist() == [[[10, 20, 30, 40], [11, 21, 31, 41]]], str(got.tolist()))
        bad = path.with_name("bad.png")
        bad.write_bytes(png(b"\x09" + bytes(8)))
        try:
            gr.read_png(bad)
            msg = ""
        except ValueError as e:
            msg = str(e)
        check("read_png: filter type 9 raises ValueError", "filter" in msg, msg)
        notpng = path.with_name("no.png")
        notpng.write_bytes(b"hello")
        try:
            gr.read_png(notpng)
            msg = ""
        except ValueError as e:
            msg = str(e)
        check("read_png: not a PNG raises ValueError", "not a PNG" in msg, msg)

        # write_rad round trip with a reader of the format (header, level table, markers, zlib levels).
        frame = gr.Frame(x0=-100.0, y1=200.0, upp=2.0, size=4)
        images = [rgba[:, :4].copy(), (rgba[:, :4] // 2).copy()]
        markers = [gr.Marker(1, "A", 1.0, 2.0, 3.0), gr.Marker(2, "R", -4.0, 5.0, 6.0)]
        out = Path(t) / "m.rad"
        size = gr.write_rad(out, frame, (-100.0, -50.0, 100.0, 200.0), [64.0], images, markers)
        data = out.read_bytes()
        check("write_rad: size is returned", size == len(data))
        check("write_rad: no .new file is left", not list(Path(t).glob("*.new")))
        magic = data[:4]
        version, sz, x0, y1, upp = struct.unpack_from("<IIfff", data, 4)
        pos = 4 + 20
        bounds = struct.unpack_from("<4f", data, pos)
        pos += 16
        (nlevels,) = struct.unpack_from("<I", data, pos)
        pos += 4
        levels = [struct.unpack_from("<fI", data, pos + 8 * i) for i in range(nlevels)]
        pos += 8 * nlevels
        (nmarkers,) = struct.unpack_from("<I", data, pos)
        pos += 4
        read_markers = []
        for _ in range(nmarkers):
            kind, label, x, y, z = struct.unpack_from("<B3sfff", data, pos)
            read_markers.append((kind, label.rstrip(b"\0").decode(), x, y, z))
            pos += 16
        check("write_rad: header", (magic, version, sz, x0, y1, upp) == (gr.RAD_MAGIC, gr.RAD_VERSION, 4, -100.0, 200.0, 2.0))
        check("write_rad: bounds", bounds == (-100.0, -50.0, 100.0, 200.0))
        check("write_rad: level table", nlevels == 2 and levels[0][0] == -1e9 and levels[1][0] == 64.0)
        check("write_rad: markers", read_markers == [(1, "A", 1.0, 2.0, 3.0), (2, "R", -4.0, 5.0, 6.0)], str(read_markers))
        images_back = []
        for _, length in levels:
            images_back.append(np.frombuffer(zlib.decompress(data[pos:pos + length]), dtype=np.uint8).reshape(4, 4, 4))
            pos += length
        check("write_rad: level images", all(np.array_equal(a, b) for a, b in zip(images, images_back, strict=True)) and pos == len(data))


def main() -> int:
    for test in (test_parse_entities, test_inside_polygon, test_morphology, test_label_runs, test_find_splits,
                 test_sites, test_png_and_rad):
        try:
            test()
        except Exception as exc:  # noqa: BLE001
            check(test.__name__, False, f"{type(exc).__name__}: {exc}")
    print("TEST PASSED" if not fails else f"TEST FAILED ({fails})")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
