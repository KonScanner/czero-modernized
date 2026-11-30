#!/usr/bin/env python3
"""Make CS2-style radar images for Counter-Strike: Condition Zero maps.

The client wrapper (client/cs2_crosshair.c) draws the
radar from these files. For each map, this tool reads two inputs:

  - the BSP file (version 30): the faces of the world and of the solid brush
    entities, and the entities (bomb sites, rescue zones);
  - the bot nav mesh (.nav, versions 3 to 5): the areas where a player can
    stand, with their heights and place names. A map with no .nav file gets a
    walk mesh: the floor points where the player hull of the BSP fits, which
    a player can reach from a spawn point (steps, crouch jumps, water, ladders).

  The tool looks for the files in the same order as the game (with -addons):
  czero_addon, czero, czero_downloads, cstrike, cstrike_downloads.

Method:
  1. A floor is a face that points up (normal z >= 0.7). A floor is
     "reachable" when a nav area is at its position and at its height
     (+/- 20 units). So roofs, wall tops and sky boxes are not floors.
     Bomb site letters come from the nav place names in the site (the most
     area), else from the entity order, as the bots use.
  2. Levels: where reachable floors are above each other (more than 96 units
     apart) on more than 12% of the floor area (20% for a further split), the
     tool finds the height that divides them best. Each level gets its own image. A level is used when
     the feet of the player are at or above its split height.
  3. Each image is a top view. The tool keeps up to 3 floors above each other
     in each pixel. A level shows its own floor where it has one, else the
     floor below (a cut-away view), else the floor above; floors of other
     levels are dim. A pixel with one floor only is never cut. High floors
     are light and low floors are darker. The image
     has a light outline at the edge of the floor, a soft inner shadow, dark
     lines at ledges, a blue tint under water, and a dark fill for objects
     that floors surround (boxes, pillars, small buildings).

Output: one <map>.rad file (header + zlib RGBA for each level, read by the
wrapper), and with --preview one PNG for each level.

Usage:
  gen_radar.py [--game DIR] [--out DIR] [--preview DIR] [--size N] [--icons PNG] [--walk] [MAP ...]
  With no MAP, the tool makes a file for each map in the map folders.
  --walk uses the walk mesh also for a map that has a .nav file (to compare).
  --icons writes icons.rad from the icon atlas (radar_icons.svg, exported
  with VectorCraft at scale 2 to radar_icons.png: 16 cells of 128 px).
"""

from __future__ import annotations

import argparse
import math
import struct
import sys
import zlib
from collections import deque
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np

GAME = Path.home() / ".local/share/Steam/steamapps/common/Half-Life"
# The search order of the game (started with -addons): the first file found is the one it loads.
MAP_DIRS = ("czero_addon/maps", "czero/maps", "czero_downloads/maps", "cstrike/maps", "cstrike_downloads/maps")
OUT_DIR = "czero/addons/cs2_crosshair/radar"

RAD_MAGIC = b"CSRD"
RAD_VERSION = 1

FLOOR_NORMAL_Z = 0.7      # GoldSrc walkable slope
NAV_Z_TOLERANCE = 20.0    # floor face height vs nav area height
NAV_XY_MARGIN = 24.0      # nav areas stop about one hull radius before walls
LEVEL_GAP = 96.0          # two floors this far apart are two levels
LEVEL_MIN_OVERLAP = (0.12, 0.20)  # part of the floor area with two levels, for a split (first, more)
LEDGE_HEIGHT = 24.0       # a drop higher than a step
HOLE_MAX_AREA = 512.0 * 512.0  # enclosed objects up to this size get a fill
OBJECT_MAX_SIZE = 200.0   # raised floors up to this size (units) are objects (boxes)
OBJECT_HEIGHT = 30.0      # an object stands this much higher than the floor around it
OBJECT_RING = 24.0        # the floor around an object: this far from its edge
DIM_LEVEL = 0.2           # brightness of floors of other levels
HEIGHT_SPAN_MIN = 384.0   # height range (units) for the full light-to-dark scale
MARGIN_UNITS = 96.0

SKIP_TEXTURES = ("sky", "aaatrigger", "clip", "null", "origin", "bevel", "hint", "skip")
SOLID_ENTITIES = {
    "func_wall", "func_wall_toggle", "func_breakable", "func_door", "func_door_rotating",
    "func_pushable", "func_plat", "func_conveyor", "func_guntarget", "momentary_door",
}
WATER_ENTITIES = {"func_water"}


# ---------------------------------------------------------------- BSP


@dataclass
class Face:
    points: np.ndarray        # (k, 3) world points
    normal: np.ndarray        # (3,)
    dist: float
    texture: str
    water: bool = False


@dataclass
class Bsp:
    faces: list[Face]
    entities: list[dict[str, str]]
    models: list[tuple[np.ndarray, np.ndarray, int, int]]  # mins, maxs, firstface, numfaces
    planes: np.ndarray        # (n, 4) normal x, y, z and distance
    nodes: np.ndarray         # (n, 3) plane, front child, back child (child < 0: leaf -child - 1)
    leaf_contents: np.ndarray  # (n,) contents of each leaf
    clipnodes: np.ndarray     # (n, 3) plane, front child, back child (child >= 0xFFF0: contents)
    heads: np.ndarray         # (4,) head node of each hull of the world


def parse_entities(text: str) -> list[dict[str, str]]:
    entities: list[dict[str, str]] = []
    current: dict[str, str] | None = None
    i, n = 0, len(text)
    tokens: list[str] = []
    while i < n:
        c = text[i]
        if c == '"':
            j = text.find('"', i + 1)
            if j < 0:
                break
            tokens.append(text[i + 1:j])
            i = j + 1
        elif c in "{}":
            tokens.append(c)
            i += 1
        else:
            i += 1
    key = None
    for t in tokens:
        if t == "{":
            current = {}
        elif t == "}":
            if current is not None:
                entities.append(current)
            current = None
        elif current is not None:
            if key is None:
                key = t
            else:
                current[key] = t
                key = None
    return entities


def read_bsp(path: Path) -> Bsp:
    data = path.read_bytes()
    version = struct.unpack_from("<i", data, 0)[0]
    if version != 30:
        raise ValueError(f"{path.name}: BSP version {version}, not 30")
    lumps = [struct.unpack_from("<ii", data, 4 + 8 * i) for i in range(15)]

    def lump(i: int) -> bytes:
        ofs, length = lumps[i]
        return data[ofs:ofs + length]

    entities = parse_entities(lump(0).decode("latin-1"))
    planes = np.frombuffer(lump(1), dtype=np.dtype([("n", "<f4", 3), ("d", "<f4"), ("t", "<i4")]))
    vertexes = np.frombuffer(lump(3), dtype="<f4").reshape(-1, 3)
    texinfo = np.frombuffer(lump(6), dtype=np.dtype([("v", "<f4", 8), ("mip", "<i4"), ("fl", "<i4")]))
    faces_raw = np.frombuffer(lump(7), dtype=np.dtype([
        ("plane", "<u2"), ("side", "<u2"), ("firstedge", "<i4"), ("numedges", "<u2"),
        ("texinfo", "<u2"), ("styles", "u1", 4), ("light", "<i4")]))
    edges = np.frombuffer(lump(12), dtype="<u2").reshape(-1, 2)
    surfedges = np.frombuffer(lump(13), dtype="<i4")
    models_raw = np.frombuffer(lump(14), dtype=np.dtype([
        ("mins", "<f4", 3), ("maxs", "<f4", 3), ("origin", "<f4", 3), ("head", "<i4", 4),
        ("leafs", "<i4"), ("first", "<i4"), ("num", "<i4")]))

    tex = lump(2)
    count = struct.unpack_from("<i", tex, 0)[0]
    names = []
    for i in range(count):
        ofs = struct.unpack_from("<i", tex, 4 + 4 * i)[0]
        if ofs < 0:
            names.append("")
            continue
        raw = tex[ofs:ofs + 16]
        names.append(raw.split(b"\0")[0].decode("latin-1").lower())

    faces: list[Face] = []
    for f in faces_raw:
        se = surfedges[f["firstedge"]:f["firstedge"] + f["numedges"]]
        idx = np.where(se >= 0, edges[np.abs(se), 0], edges[np.abs(se), 1])
        pts = vertexes[idx].astype(np.float64)
        pl = planes[f["plane"]]
        normal = pl["n"].astype(np.float64)
        dist = float(pl["d"])
        if f["side"]:
            normal, dist = -normal, -dist
        mip = texinfo[f["texinfo"]]["mip"]
        name = names[mip] if 0 <= mip < len(names) else ""
        faces.append(Face(pts, normal, dist, name, water=name.startswith(("!", "*"))))
    models = [(m["mins"].astype(np.float64), m["maxs"].astype(np.float64), int(m["first"]), int(m["num"]))
              for m in models_raw]
    plane_table = np.concatenate([planes["n"].astype(np.float64), planes["d"].astype(np.float64)[:, None]], axis=1)
    nodes_raw = np.frombuffer(lump(5), dtype=np.dtype([
        ("plane", "<i4"), ("child", "<i2", 2), ("mins", "<i2", 3), ("maxs", "<i2", 3),
        ("firstface", "<u2"), ("numfaces", "<u2")]))
    clip_raw = np.frombuffer(lump(9), dtype=np.dtype([("plane", "<i4"), ("child", "<u2", 2)]))
    leafs_raw = np.frombuffer(lump(10), dtype=np.dtype([
        ("contents", "<i4"), ("visofs", "<i4"), ("mins", "<i2", 3), ("maxs", "<i2", 3),
        ("firstmark", "<u2"), ("nummarks", "<u2"), ("ambient", "u1", 4)]))
    nodes = np.concatenate([nodes_raw["plane"][:, None].astype(np.int64),
                            nodes_raw["child"].astype(np.int64)], axis=1)
    clipnodes = np.concatenate([clip_raw["plane"][:, None].astype(np.int64),
                                clip_raw["child"].astype(np.int64)], axis=1)
    heads = models_raw[0]["head"].astype(np.int64) if len(models_raw) else np.zeros(4, dtype=np.int64)
    return Bsp(faces, entities, models, plane_table, nodes, leafs_raw["contents"].astype(np.int64),
               clipnodes, heads)


def world_faces(bsp: Bsp) -> list[Face]:
    """The faces of the world and of the solid and water brush entities."""
    _, _, first, num = bsp.models[0]
    out = list(bsp.faces[first:first + num])
    for ent in bsp.entities:
        cls = ent.get("classname", "")
        model = ent.get("model", "")
        if not model.startswith("*") or (cls not in SOLID_ENTITIES and cls not in WATER_ENTITIES):
            continue
        k = int(model[1:])
        if k <= 0 or k >= len(bsp.models):
            continue
        origin = np.zeros(3)
        if "origin" in ent:
            try:
                origin = np.array([float(v) for v in ent["origin"].split()[:3]])
            except ValueError:
                origin = np.zeros(3)
        _, _, first, num = bsp.models[k]
        for f in bsp.faces[first:first + num]:
            pts = f.points + origin
            dist = f.dist + float(np.dot(f.normal, origin))
            out.append(Face(pts, f.normal, dist, f.texture, water=f.water or cls in WATER_ENTITIES))
    return out


# ---------------------------------------------------------------- NAV


@dataclass
class Nav:
    lo: np.ndarray        # (n, 2) x, y min
    hi: np.ndarray        # (n, 2) x, y max
    z: np.ndarray         # (n, 4) nw (lo.x, lo.y), ne (hi.x, lo.y), se (hi.x, hi.y), sw (lo.x, hi.y)
    place: np.ndarray     # (n,) place index, 0 = none
    places: list[str] = field(default_factory=list)

    def z_at(self, i: np.ndarray, x: np.ndarray, y: np.ndarray) -> np.ndarray:
        w = np.maximum(self.hi[i, 0] - self.lo[i, 0], 1e-3)
        h = np.maximum(self.hi[i, 1] - self.lo[i, 1], 1e-3)
        u = np.clip((x - self.lo[i, 0]) / w, 0.0, 1.0)
        v = np.clip((y - self.lo[i, 1]) / h, 0.0, 1.0)
        z = self.z[i]
        top = z[:, 0] + (z[:, 1] - z[:, 0]) * u
        bottom = z[:, 3] + (z[:, 2] - z[:, 3]) * u
        return top + (bottom - top) * v


class Reader:
    def __init__(self, data: bytes) -> None:
        self.data = data
        self.pos = 0

    def take(self, fmt: str) -> tuple:
        values = struct.unpack_from("<" + fmt, self.data, self.pos)
        self.pos += struct.calcsize("<" + fmt)
        return values

    def one(self, fmt: str) -> int | float:
        return self.take(fmt)[0]


def read_nav(path: Path) -> Nav:
    r = Reader(path.read_bytes())
    magic, version = r.take("II")
    if magic != 0xFEEDFACE or version > 5:
        raise ValueError(f"{path.name}: not a CZ nav file (version {version})")
    if version >= 4:
        r.one("I")  # BSP size
    places: list[str] = []
    if version >= 5:
        for _ in range(r.one("H")):
            length = r.one("H")
            places.append(r.data[r.pos:r.pos + length].split(b"\0")[0].decode("latin-1"))
            r.pos += length
    count = r.one("I")
    lo = np.zeros((count, 2))
    hi = np.zeros((count, 2))
    zs = np.zeros((count, 4))
    place = np.zeros(count, dtype=np.int32)
    for a in range(count):
        r.one("I")   # id
        r.one("B")   # attributes
        x0, y0, z0, x1, y1, z1 = r.take("6f")
        ne_z, sw_z = r.take("2f")
        lo[a] = (x0, y0)
        hi[a] = (x1, y1)
        zs[a] = (z0, ne_z, z1, sw_z)
        for _ in range(4):
            n = r.one("I")
            r.pos += 4 * n
        spots = r.one("B")
        r.pos += spots * (12 if version == 1 else 17)
        approach = r.one("B")
        r.pos += approach * 14
        encounters = r.one("I")
        if version < 3:
            for _ in range(encounters):
                r.pos += 32
                n = r.one("B")
                r.pos += n * 16
            continue
        for _ in range(encounters):
            r.pos += 10
            n = r.one("B")
            r.pos += n * 5
        if version >= 5:
            place[a] = r.one("H")
    return Nav(lo, hi, zs, place, places)


class NavGrid:
    """Finds the nav areas near a point."""

    CELL = 64.0

    def __init__(self, nav: Nav, margin: float) -> None:
        self.nav = nav
        self.cells: dict[tuple[int, int], list[int]] = {}
        for i in range(len(nav.lo)):
            cx0 = math.floor((nav.lo[i, 0] - margin) / self.CELL)
            cx1 = math.floor((nav.hi[i, 0] + margin) / self.CELL)
            cy0 = math.floor((nav.lo[i, 1] - margin) / self.CELL)
            cy1 = math.floor((nav.hi[i, 1] + margin) / self.CELL)
            for cx in range(cx0, cx1 + 1):
                for cy in range(cy0, cy1 + 1):
                    self.cells.setdefault((cx, cy), []).append(i)
        self.margin = margin

    def near(self, x: float, y: float) -> list[int]:
        return self.cells.get((math.floor(x / self.CELL), math.floor(y / self.CELL)), [])

    def stands(self, x: float, y: float, z: float, tolerance: float) -> bool:
        ids = self.near(x, y)
        if not ids:
            return False
        i = np.array(ids)
        nav = self.nav
        m = self.margin
        ok = ((x >= nav.lo[i, 0] - m) & (x <= nav.hi[i, 0] + m)
              & (y >= nav.lo[i, 1] - m) & (y <= nav.hi[i, 1] + m))
        if not ok.any():
            return False
        i = i[ok]
        zz = nav.z_at(i, np.full(len(i), x), np.full(len(i), y))
        return bool((np.abs(zz - z) <= tolerance).any())


# ---------------------------------------------------------------- walk mesh (no .nav file)

PASSABLE = (-1, -3, -4, -5)   # contents: empty, water, slime, lava
CONTENTS_WATER = -3
HULL_STAND, HULL_DUCK = 1, 3
HULL_LIFT = {HULL_STAND: 36.0, HULL_DUCK: 18.0}  # height of the hull origin over the feet
SLOPE_LIFT = (1.0, 9.0, 17.0, 25.0)  # more height for a hull on a slope
WALK_CELL = 16.0
JUMP_CROUCH_HEIGHT = 58.0     # the CZ bot nav generator uses the same value
LADDER_REACH = 32.0
DEADLY_DAMAGE = 100.0
SPAWN_CLASSES = ("info_player_start", "info_player_deathmatch", "info_vip_start", "hostage_entity")
WALK_NEIGHBOURS = ((1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1))


def hull_contents(bsp: Bsp, hull: int, pts: np.ndarray) -> np.ndarray:
    """The contents of the world at each point. Hull 0 = a point, 1 = a standing player, 3 = a ducked player."""
    out = np.full(len(pts), -2, dtype=np.int64)
    num = np.full(len(pts), int(bsp.heads[hull]), dtype=np.int64)
    idx = np.arange(len(pts))
    table = bsp.nodes if hull == 0 else bsp.clipnodes
    for _ in range(4096):
        if not idx.size:
            break
        rows = table[num]
        plane = bsp.planes[rows[:, 0]]
        d = np.einsum("ij,ij->i", plane[:, :3], pts[idx]) - plane[:, 3]
        child = np.where(d >= 0.0, rows[:, 1], rows[:, 2])
        if hull == 0:
            done = child < 0
            out[idx[done]] = bsp.leaf_contents[-child[done] - 1]
        else:
            done = child >= 0xFFF0
            out[idx[done]] = child[done] - 0x10000
        num, idx = child[~done], idx[~done]
    return out


def walk_points(faces: list[Face]) -> tuple[np.ndarray, np.ndarray]:
    """Floor points on a WALK_CELL grid, and the centre of each floor that is too small for the grid."""
    pts, planes = [], []
    half = WALK_CELL / 2.0
    for f in faces:
        if f.water or f.normal[2] < FLOOR_NORMAL_Z or f.texture.startswith(SKIP_TEXTURES):
            continue
        mn, mx = f.points.min(axis=0), f.points.max(axis=0)
        xs = np.arange(math.ceil((mn[0] - half) / WALK_CELL), math.floor((mx[0] - half) / WALK_CELL) + 1)
        ys = np.arange(math.ceil((mn[1] - half) / WALK_CELL), math.floor((mx[1] - half) / WALK_CELL) + 1)
        gx, gy = np.meshgrid(xs * WALK_CELL + half, ys * WALK_CELL + half)
        gx, gy = gx.ravel(), gy.ravel()
        inside = inside_polygon(f.points[:, :2], gx, gy) if gx.size else np.zeros(0, dtype=bool)
        if inside.any():
            x, y = gx[inside], gy[inside]
        else:
            c = f.points.mean(axis=0)
            x, y = np.array([c[0]]), np.array([c[1]])
        n = f.normal
        z = (f.dist - n[0] * x - n[1] * y) / n[2]
        pts.append(np.stack([x, y, z], axis=1))
        planes.append(np.broadcast_to(np.append(n, f.dist), (len(x), 4)))
    if not pts:
        return np.zeros((0, 3)), np.zeros((0, 4))
    p, pl = np.concatenate(pts), np.concatenate(planes)
    key = np.stack([np.round(p[:, 0]), np.round(p[:, 1]), np.round(p[:, 2] / 2.0)], axis=1)
    _, first = np.unique(key, axis=0, return_index=True)
    return p[first], pl[first]


def neighbour_pairs(pos: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """All pairs of points in next grid cells (8 directions, all floors above each other)."""
    cell = np.floor(pos[:, :2] / WALK_CELL).astype(np.int64)
    cell -= cell.min(axis=0) - 1
    span = int(cell[:, 1].max()) + 2
    key = cell[:, 0] * span + cell[:, 1]
    order = np.argsort(key, kind="stable")
    sorted_key = key[order]
    src, dst = [], []
    for dx, dy in WALK_NEIGHBOURS:
        want = key + dx * span + dy
        lo = np.searchsorted(sorted_key, want, "left")
        count = np.searchsorted(sorted_key, want, "right") - lo
        for j in range(int(count.max())):
            a = np.flatnonzero(count > j)
            src.append(a)
            dst.append(order[lo[a] + j])
    return np.concatenate(src), np.concatenate(dst)


def walk_nav(bsp: Bsp, faces: list[Face], log: list[str]) -> Nav | None:
    """A nav mesh for a map with no .nav file: the floor points that a player can reach from a spawn.

    A floor point is a place to stand when the standing (or the ducked) player hull of the BSP fits over
    it. Two next points connect when the step up is not more than a crouch jump (or there is water
    to swim up in), and the hull fits between them. A ladder connects all points near it.
    """
    if not len(bsp.clipnodes):
        log.append("  no clip hulls in the BSP")
        return None
    pos, plane = walk_points(faces)
    n = len(pos)
    origin = np.full(n, np.nan)
    duck = np.zeros(n, dtype=bool)
    for hull in (HULL_STAND, HULL_DUCK):
        todo = np.flatnonzero(np.isnan(origin))
        for lift in SLOPE_LIFT:
            if not todo.size:
                break
            z = pos[todo, 2] + HULL_LIFT[hull] + lift
            ok = np.isin(hull_contents(bsp, hull, np.stack([pos[todo, 0], pos[todo, 1], z], axis=1)), PASSABLE)
            origin[todo[ok]] = z[ok]
            duck[todo[ok]] = hull == HULL_DUCK
            todo = todo[~ok]
    keep = ~np.isnan(origin)
    body = pos + np.array([0.0, 0.0, HULL_LIFT[HULL_STAND]])
    for ent in bsp.entities:
        if ent.get("classname") != "trigger_hurt":
            continue
        try:
            damage = float(ent.get("dmg", "0"))
        except ValueError:
            damage = 0.0
        box = entity_box(bsp, ent)
        if damage >= DEADLY_DAMAGE and box is not None:
            keep &= ~np.all((body >= box[0]) & (body <= box[1]), axis=1)
    pos, plane, origin, duck = pos[keep], plane[keep], origin[keep], duck[keep]
    n = len(pos)
    if not n:
        log.append("  no floor point fits the player hull")
        return None

    src, dst = neighbour_pairs(pos)
    dz = pos[dst, 2] - pos[src, 2]
    ok = dz <= JUMP_CROUCH_HEIGHT
    high = np.flatnonzero(~ok)
    if high.size:
        probe = (pos[src[high]] + pos[dst[high]]) / 2.0
        probe[:, 2] = pos[dst[high], 2] - 24.0
        ok[high] = hull_contents(bsp, 0, probe) == CONTENTS_WATER
    src, dst = src[ok], dst[ok]
    test = np.flatnonzero(np.abs(pos[dst, 2] - pos[src, 2]) > 1.0)
    if test.size:
        a, b = src[test], dst[test]
        feet = origin - np.where(duck, HULL_LIFT[HULL_DUCK], HULL_LIFT[HULL_STAND])
        low = duck[a] | duck[b]
        probe = (pos[a] + pos[b]) / 2.0
        probe[:, 2] = np.maximum(feet[a], feet[b]) + np.where(low, HULL_LIFT[HULL_DUCK], HULL_LIFT[HULL_STAND])
        fits = np.ones(test.size, dtype=bool)
        for hull, sel in ((HULL_STAND, ~low), (HULL_DUCK, low)):
            if sel.any():
                fits[sel] = np.isin(hull_contents(bsp, hull, probe[sel]), PASSABLE)
        blocked = np.zeros(len(src), dtype=bool)
        blocked[test[~fits]] = True
        src, dst = src[~blocked], dst[~blocked]

    links_src, links_dst = [src], [dst]
    nodes = n
    ladders = 0
    for ent in bsp.entities:
        box = entity_box(bsp, ent) if ent.get("classname") == "func_ladder" else None
        if box is None:
            continue
        lo, hi = box
        near = np.flatnonzero(
            (pos[:, 0] >= lo[0] - LADDER_REACH) & (pos[:, 0] <= hi[0] + LADDER_REACH)
            & (pos[:, 1] >= lo[1] - LADDER_REACH) & (pos[:, 1] <= hi[1] + LADDER_REACH)
            & (pos[:, 2] >= lo[2] - 64.0) & (pos[:, 2] <= hi[2] + 16.0))
        if near.size:
            links_src += [near, np.full(near.size, nodes)]
            links_dst += [np.full(near.size, nodes), near]
            nodes += 1
            ladders += 1

    seeds = []
    for ent in bsp.entities:
        if ent.get("classname") not in SPAWN_CLASSES or "origin" not in ent:
            continue
        try:
            o = [float(v) for v in ent["origin"].split()[:3]]
        except ValueError:
            continue
        near = np.flatnonzero((np.abs(pos[:, 0] - o[0]) <= 24.0) & (np.abs(pos[:, 1] - o[1]) <= 24.0)
                              & (pos[:, 2] <= o[2] + 8.0) & (pos[:, 2] >= o[2] - 128.0))
        if near.size:
            seeds.append(int(near[np.argmax(pos[near, 2])]))
    if not seeds:
        log.append("  no spawn point is on a floor")
        return None

    all_src, all_dst = np.concatenate(links_src), np.concatenate(links_dst)
    order = np.argsort(all_src, kind="stable")
    ptr = np.searchsorted(all_src[order], np.arange(nodes + 1)).tolist()
    targets = all_dst[order].tolist()
    seen = bytearray(nodes)
    queue = deque(seeds)
    for v in seeds:
        seen[v] = 1
    while queue:
        v = queue.popleft()
        for w in targets[ptr[v]:ptr[v + 1]]:
            if not seen[w]:
                seen[w] = 1
                queue.append(w)
    reached = np.frombuffer(bytes(seen), dtype=np.uint8)[:n].astype(bool)

    p, pl = pos[reached], plane[reached]
    lo = p[:, :2] - WALK_CELL / 2.0
    hi = p[:, :2] + WALK_CELL / 2.0

    def corner(x: np.ndarray, y: np.ndarray) -> np.ndarray:
        return (pl[:, 3] - pl[:, 0] * x - pl[:, 1] * y) / pl[:, 2]

    zs = np.stack([corner(lo[:, 0], lo[:, 1]), corner(hi[:, 0], lo[:, 1]),
                   corner(hi[:, 0], hi[:, 1]), corner(lo[:, 0], hi[:, 1])], axis=1)
    log.append(f"  walk mesh: {len(p)} of {n} floor points reached from {len(seeds)} spawns, "
               f"{int(duck[reached].sum())} ducked, {ladders} ladders")
    return Nav(lo, hi, zs, np.zeros(len(p), dtype=np.int32), [])


# ---------------------------------------------------------------- floors


def face_samples(face: Face, spacing: float) -> np.ndarray:
    """Points on the face: the corners (a little inside), the centre and a grid."""
    pts = face.points
    centre = pts.mean(axis=0)
    out = [centre, *(p + (centre - p) * 0.1 for p in pts)]
    mn, mx = pts.min(axis=0), pts.max(axis=0)
    if (mx[0] - mn[0]) > spacing or (mx[1] - mn[1]) > spacing:
        xs = np.arange(mn[0] + spacing / 2, mx[0], spacing)
        ys = np.arange(mn[1] + spacing / 2, mx[1], spacing)
        if len(xs) * len(ys) <= 4096:
            gx, gy = np.meshgrid(xs, ys)
            gx, gy = gx.ravel(), gy.ravel()
            inside = inside_polygon(pts[:, :2], gx, gy)
            n = face.normal
            gz = (face.dist - n[0] * gx[inside] - n[1] * gy[inside]) / n[2]
            out.extend(np.stack([gx[inside], gy[inside], gz], axis=1))
    return np.array(out)


def inside_polygon(poly: np.ndarray, x: np.ndarray, y: np.ndarray) -> np.ndarray:
    """Points inside a convex polygon (either winding)."""
    k = len(poly)
    area = 0.0
    for i in range(k):
        a, b = poly[i], poly[(i + 1) % k]
        area += a[0] * b[1] - b[0] * a[1]
    sign = 1.0 if area >= 0 else -1.0
    inside = np.ones(x.shape, dtype=bool)
    for i in range(k):
        a, b = poly[i], poly[(i + 1) % k]
        cross = (b[0] - a[0]) * (y - a[1]) - (b[1] - a[1]) * (x - a[0])
        inside &= cross * sign >= -1e-6
    return inside


def classify(faces: list[Face], grid: NavGrid) -> tuple[list[Face], list[Face]]:
    floors, water = [], []
    for f in faces:
        if f.water:
            if abs(f.normal[2]) > 0.9:
                water.append(f)
            continue
        if f.normal[2] < FLOOR_NORMAL_Z or f.texture.startswith(SKIP_TEXTURES):
            continue
        for p in face_samples(f, 32.0):
            if grid.stands(p[0], p[1], p[2], NAV_Z_TOLERANCE):
                floors.append(f)
                break
    return floors, water


# ---------------------------------------------------------------- raster


@dataclass
class Frame:
    x0: float
    y1: float
    upp: float
    size: int

    def to_pixels(self, pts: np.ndarray) -> np.ndarray:
        return np.stack([(pts[:, 0] - self.x0) / self.upp, (self.y1 - pts[:, 1]) / self.upp], axis=1)


def raster_faces(frame: Frame, faces: list[Face], zmin: float,
                 zmax: float | np.ndarray) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Top view: the highest face point in [zmin, zmax) for each pixel, its normal z and face index.

    zmax is one height or one height for each pixel.
    """
    n = frame.size
    zmax_px = np.broadcast_to(np.asarray(zmax, dtype=np.float32), (n, n))
    zbuf = np.full((n, n), -np.inf, dtype=np.float32)
    nz = np.zeros((n, n), dtype=np.float32)
    fid = np.full((n, n), -1, dtype=np.int32)
    for index, f in enumerate(faces):
        poly = frame.to_pixels(f.points)
        ix0 = max(math.floor(poly[:, 0].min()), 0)
        ix1 = min(math.ceil(poly[:, 0].max()), n - 1)
        iy0 = max(math.floor(poly[:, 1].min()), 0)
        iy1 = min(math.ceil(poly[:, 1].max()), n - 1)
        if ix1 < ix0 or iy1 < iy0:
            continue
        px = np.arange(ix0, ix1 + 1) + 0.5
        py = np.arange(iy0, iy1 + 1) + 0.5
        gx, gy = np.meshgrid(px, py)
        inside = inside_polygon(poly, gx, gy)
        # Thin faces: also mark the pixels that the corners fall in.
        if not inside.any():
            for p in poly:
                cx, cy = int(p[0]) - ix0, int(p[1]) - iy0
                if 0 <= cx < inside.shape[1] and 0 <= cy < inside.shape[0]:
                    inside[cy, cx] = True
        if not inside.any():
            continue
        wx = frame.x0 + gx * frame.upp
        wy = frame.y1 - gy * frame.upp
        nrm = f.normal
        z = (f.dist - nrm[0] * wx - nrm[1] * wy) / nrm[2]
        sub = zbuf[iy0:iy1 + 1, ix0:ix1 + 1]
        take = inside & (z >= zmin) & (z < zmax_px[iy0:iy1 + 1, ix0:ix1 + 1]) & (z > sub)
        sub[take] = z[take]
        nz[iy0:iy1 + 1, ix0:ix1 + 1][take] = nrm[2]
        fid[iy0:iy1 + 1, ix0:ix1 + 1][take] = index
    return zbuf, nz, fid


STACK_DEPTH = 3   # floors above each other that the tool keeps for each pixel


@dataclass
class Stack:
    """Up to STACK_DEPTH floors for each pixel, highest first (-inf = none)."""
    z: list[np.ndarray]
    nz: list[np.ndarray]
    fid: list[np.ndarray]


def floor_stack(frame: Frame, floors: list[Face]) -> Stack:
    z, nz, fid = [], [], []
    bound: float | np.ndarray = np.inf
    for _ in range(STACK_DEPTH):
        zz, nn, ff = raster_faces(frame, floors, -np.inf, bound)
        if not np.isfinite(zz).any():
            break
        z.append(zz)
        nz.append(nn)
        fid.append(ff)
        bound = np.where(np.isfinite(zz), zz - LEVEL_GAP, -np.inf).astype(np.float32)
    return Stack(z, nz, fid)


def compose_level(stack: Stack, zlo: float, zhi: float) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    """The floor that the level shows in each pixel, and whether it is dim.

    A pixel with a floor in [zlo, zhi) shows the highest such floor. Else it
    shows the highest floor below the level (a cut-away view), else the
    lowest floor above it. Only floors in the level are bright. A pixel with
    one floor only is also bright when that floor is near the level (less
    than LEVEL_GAP out of its range): there is nothing to cut there, and a
    hill must not go dark for a step over the split height.
    """
    shape = stack.z[0].shape
    z = np.full(shape, -np.inf, dtype=np.float32)
    nz = np.zeros(shape, dtype=np.float32)
    fid = np.full(shape, -1, dtype=np.int32)
    done = np.zeros(shape, dtype=bool)
    dim = np.zeros(shape, dtype=bool)
    layers = list(zip(stack.z, stack.nz, stack.fid, strict=True))
    # 1. In the level: the highest floor first.
    for zz, nn, ff in layers:
        take = ~done & np.isfinite(zz) & (zz >= zlo) & (zz < zhi)
        z[take], nz[take], fid[take] = zz[take], nn[take], ff[take]
        done |= take
    # 2. Below the level.
    for zz, nn, ff in layers:
        take = ~done & np.isfinite(zz) & (zz < zlo)
        z[take], nz[take], fid[take] = zz[take], nn[take], ff[take]
        dim |= take
        done |= take
    # 3. Above the level: the lowest floor.
    for zz, nn, ff in reversed(layers):
        take = ~done & np.isfinite(zz)
        z[take], nz[take], fid[take] = zz[take], nn[take], ff[take]
        dim |= take
        done |= take
    single = np.isfinite(stack.z[0])
    if len(stack.z) > 1:
        single &= ~np.isfinite(stack.z[1])
    near = (z >= zlo - LEVEL_GAP) & (z < zhi + LEVEL_GAP)
    dim &= ~(single & near)
    return z, nz, fid, dim


def raised_objects(zbuf: np.ndarray, fid: np.ndarray, upp: float) -> np.ndarray:
    """Small floors that stand higher than all floor around them: boxes and the like."""
    floor = np.isfinite(zbuf)
    out = np.zeros(zbuf.shape, dtype=bool)
    max_pixels = (OBJECT_MAX_SIZE / upp) ** 2
    ring_px = max(round(OBJECT_RING / upp), 2)
    ids, counts = np.unique(fid[fid >= 0], return_counts=True)
    small = set(ids[counts <= max_pixels].tolist())
    if not small:
        return out
    # Bounding boxes of the small faces, in one pass.
    flat = fid.ravel()
    order = np.argsort(flat, kind="stable")
    sorted_ids = flat[order]
    starts = np.searchsorted(sorted_ids, ids)
    ends = np.searchsorted(sorted_ids, ids, side="right")
    w = fid.shape[1]
    for index, a, b in zip(ids.tolist(), starts.tolist(), ends.tolist(), strict=True):
        if index not in small:
            continue
        pix = order[a:b]
        py, px = pix // w, pix % w
        y0, y1 = max(py.min() - ring_px, 0), min(py.max() + ring_px + 1, fid.shape[0])
        x0, x1 = max(px.min() - ring_px, 0), min(px.max() + ring_px + 1, w)
        mask = fid[y0:y1, x0:x1] == index
        grown = mask.copy()
        for _ in range(ring_px):
            grown = dilate(grown)
        ring = grown & ~mask & floor[y0:y1, x0:x1]
        if ring.sum() < 4:
            continue
        top = float(np.median(zbuf[y0:y1, x0:x1][mask]))
        lower = zbuf[y0:y1, x0:x1][ring] < top - OBJECT_HEIGHT
        if lower.mean() >= 0.6:
            out[y0:y1, x0:x1] |= mask
    return out


# ---------------------------------------------------------------- levels


def level_splits(floors: list[Face], log: list[str]) -> list[float]:
    """The split heights between levels (empty for one level)."""
    cell = 32.0
    keys, zs = [], []
    for f in floors:
        for p in face_samples(f, 16.0):
            keys.append((math.floor(p[0] / cell), math.floor(p[1] / cell)))
            zs.append(p[2])
    if not zs:
        return []
    k = np.array(keys, dtype=np.int64)
    key = (k[:, 0] + 100000) * 200001 + (k[:, 1] + 100000)
    z = np.array(zs)
    return find_splits(key, z, -np.inf, np.inf, log, depth=0)


def find_splits(key: np.ndarray, z: np.ndarray, lo: float, hi: float, log: list[str], depth: int) -> list[float]:
    sel = (z >= lo) & (z < hi)
    key, z = key[sel], z[sel]
    if len(z) == 0 or depth >= 2:
        return []
    order = np.lexsort((z, key))
    key, z = key[order], z[order]
    cells = len(np.unique(key))
    # Pairs of points in one cell with a gap of more than LEVEL_GAP.
    same = key[1:] == key[:-1]
    gap = (z[1:] - z[:-1]) > LEVEL_GAP
    pair = same & gap
    over_cells = np.unique(key[1:][pair])
    share = len(over_cells) / max(cells, 1)
    log.append(f"  levels {lo:.0f}..{hi:.0f}: overlap {share * 100:.1f}% of {cells} cells")
    if share < LEVEL_MIN_OVERLAP[min(depth, 1)]:
        return []
    low = z[:-1][pair]
    high = z[1:][pair]
    candidates = np.unique(np.round((low + high) / 2.0 / 8.0) * 8.0)
    best, best_score = None, -1e18
    for t in candidates:
        separated = np.count_nonzero((low < t) & (high >= t))
        near = np.count_nonzero(np.abs(z - t) < 24.0)
        score = separated - 0.25 * near
        if score > best_score:
            best, best_score = float(t), score
    if best is None:
        return []
    log.append(f"  split at z {best:.0f}")
    below = find_splits(key, z, lo, best, log, depth + 1)
    above = find_splits(key, z, best, hi, log, depth + 1)
    return sorted([*below, best, *above])


# ---------------------------------------------------------------- styling


def shift(a: np.ndarray, dy: int, dx: int, fill: float | bool) -> np.ndarray:
    out = np.full_like(a, fill)
    h, w = a.shape
    ys = slice(max(dy, 0), h + min(dy, 0))
    yd = slice(max(-dy, 0), h + min(-dy, 0))
    xs = slice(max(dx, 0), w + min(dx, 0))
    xd = slice(max(-dx, 0), w + min(-dx, 0))
    out[ys, xs] = a[yd, xd]
    return out


NEIGHBOURS = [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (-1, 1), (1, -1), (1, 1)]


def erode(mask: np.ndarray) -> np.ndarray:
    out = mask.copy()
    for dy, dx in NEIGHBOURS:
        out &= shift(mask, dy, dx, False)
    return out


def dilate(mask: np.ndarray) -> np.ndarray:
    out = mask.copy()
    for dy, dx in NEIGHBOURS:
        out |= shift(mask, dy, dx, False)
    return out


def label_runs(mask: np.ndarray) -> tuple[np.ndarray, int]:
    """Connected parts (4-neighbour) of a mask, with runs and union-find."""
    h, _ = mask.shape
    parent: list[int] = []

    def find(a: int) -> int:
        while parent[a] != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a

    runs_prev: list[tuple[int, int, int]] = []
    all_runs: list[tuple[int, int, int, int]] = []
    for y in range(h):
        row = mask[y].astype(np.int8)
        d = np.diff(np.concatenate([[0], row, [0]]))
        starts = np.flatnonzero(d == 1)
        ends = np.flatnonzero(d == -1)
        runs_cur = []
        j = 0
        for s, e in zip(starts.tolist(), ends.tolist(), strict=True):
            label = len(parent)
            parent.append(label)
            while j < len(runs_prev) and runs_prev[j][1] <= s:
                j += 1
            k = j
            while k < len(runs_prev) and runs_prev[k][0] < e:
                ra, rb = find(runs_prev[k][2]), find(label)
                if ra != rb:
                    parent[rb] = ra
                k += 1
            runs_cur.append((s, e, label))
            all_runs.append((y, s, e, label))
        runs_prev = runs_cur
    labels = np.zeros(mask.shape, dtype=np.int32)
    roots: dict[int, int] = {}
    for y, s, e, label in all_runs:
        r = find(label)
        labels[y, s:e] = roots.setdefault(r, len(roots) + 1)
    return labels, len(roots)


def style_level(zbuf: np.ndarray, nz: np.ndarray, water: np.ndarray, objects: np.ndarray,
                dim: np.ndarray, upp: float) -> np.ndarray:
    floor = np.isfinite(zbuf)
    h = np.where(floor, zbuf, 0.0)
    rgba = np.zeros(zbuf.shape + (4,), dtype=np.float32)
    if not floor.any():
        return rgba.astype(np.uint8)
    bright = floor & ~dim
    # Brightness from the height, centred on the median floor of the level:
    # a flat level is mid-light, high floors lighter, low floors darker.
    lo, mid, hi = np.percentile(h[bright if bright.any() else floor], [3, 50, 97])
    span = max(hi - lo, HEIGHT_SPAN_MIN)
    hn = np.clip(0.5 + (h - mid) / span, 0.0, 1.0)
    value = 0.36 + 0.44 * hn
    value = np.where(dim, DIM_LEVEL + 0.06 * hn, value)
    # Slopes and stairs a little darker.
    value *= np.where(nz < 0.98, 0.93, 1.0)

    # Ledges: dark on the low side, light on the high side.
    ledge_low = np.zeros_like(floor)
    ledge_high = np.zeros_like(floor)
    for dy, dx in NEIGHBOURS[:4]:
        other = shift(h, dy, dx, np.nan)
        other_floor = shift(floor, dy, dx, False)
        ledge_low |= floor & other_floor & (other - h > LEDGE_HEIGHT)
        ledge_high |= floor & other_floor & (h - other > LEDGE_HEIGHT)
    value = np.where(ledge_low, value * 0.62, value)
    value = np.where(ledge_high, np.minimum(value * 1.18, 0.95), value)

    # Inner shadow: the distance to the edge of the floor, in pixels.
    depth = np.zeros(zbuf.shape, dtype=np.float32)
    inner = floor.copy()
    steps = 4
    for _ in range(steps):
        depth += inner
        inner = erode(inner)
    edge = floor & (depth <= 1)
    shade = 0.72 + 0.28 * np.clip((depth - 1) / (steps - 1), 0.0, 1.0)
    value = value * np.where(floor, shade, 1.0)

    tint = np.array([0.93, 0.97, 1.0], dtype=np.float32)
    rgb = value[..., None] * tint
    # Water: a blue tint.
    wet = floor & water
    rgb = np.where(wet[..., None], rgb * 0.6 + np.array([0.16, 0.32, 0.5], dtype=np.float32), rgb)
    # The outline.
    rgb = np.where(edge[..., None], np.array([0.86, 0.88, 0.9], dtype=np.float32), rgb)
    # Objects (boxes): a darker fill with their own outline.
    obj_edge = objects & ~erode(objects)
    obj_value = 0.3 + 0.12 * hn
    rgb = np.where((objects & ~obj_edge)[..., None], obj_value[..., None] * tint, rgb)
    rgb = np.where(obj_edge[..., None], np.array([0.72, 0.74, 0.77], dtype=np.float32), rgb)
    rgba[..., :3] = rgb
    rgba[..., 3] = np.where(floor, 0.96, 0.0)

    # Objects that floors surround: a dark fill.
    labels, count = label_runs(~floor)
    if count:
        border = np.unique(np.concatenate([labels[0], labels[-1], labels[:, 0], labels[:, -1]]))
        sizes = np.bincount(labels.ravel(), minlength=count + 1)
        max_pixels = HOLE_MAX_AREA / (upp * upp)
        fill = (sizes <= max_pixels)
        fill[border] = False
        fill[0] = False
        hole = fill[labels]
        rgba[hole, :3] = np.array([0.2, 0.215, 0.235], dtype=np.float32)
        rgba[hole, 3] = 0.8
    # Premultiplied alpha: a correct filter at the edges.
    rgba[..., :3] *= rgba[..., 3:4]
    return np.clip(rgba * 255.0 + 0.5, 0, 255).astype(np.uint8)


# ---------------------------------------------------------------- markers


@dataclass
class Marker:
    kind: int     # 1 = bomb site, 2 = rescue zone, 3 = VIP escape
    label: str
    x: float
    y: float
    z: float


def entity_box(bsp: Bsp, ent: dict[str, str]) -> tuple[np.ndarray, np.ndarray] | None:
    model = ent.get("model", "")
    if model.startswith("*"):
        k = int(model[1:])
        if 0 < k < len(bsp.models):
            return bsp.models[k][0], bsp.models[k][1]
    if "origin" in ent:
        o = np.array([float(v) for v in ent["origin"].split()[:3]])
        return o - 64.0, o + 64.0
    return None


SITE_GAP = 256.0   # brushes of one bomb site (or rescue zone) are not more than this far apart

Box = tuple[np.ndarray, np.ndarray]


def place_letter(place: str) -> str:
    """The bomb site letter of a nav place name ("BombsiteA" -> "A"), or ""."""
    p = place.lower().replace("_", "").replace(" ", "")
    for c in "abc":
        if p in (f"bombsite{c}", f"site{c}", f"bomb{c}") or p.endswith(f"site{c}"):
            return c.upper()
    return ""


def site_letter(nav: Nav, box: Box) -> tuple[str, str]:
    """The bomb site letter of most of the nav area in the box, or "", and the votes as text."""
    lo, hi = box
    overlap = (np.maximum(0.0, np.minimum(nav.hi[:, 0], hi[0]) - np.maximum(nav.lo[:, 0], lo[0]))
               * np.maximum(0.0, np.minimum(nav.hi[:, 1], hi[1]) - np.maximum(nav.lo[:, 1], lo[1])))
    z = nav.z.mean(axis=1)
    votes: dict[str, float] = {}
    for i in np.flatnonzero((overlap > 0.0) & (z >= lo[2] - 48.0) & (z <= hi[2] + 16.0)):
        p = int(nav.place[i])
        name = nav.places[p - 1] if 0 < p <= len(nav.places) else "-"
        votes[name] = votes.get(name, 0.0) + float(overlap[i])
    letters = {place_letter(k): v for k, v in votes.items() if place_letter(k)}
    total = sum(votes.values()) or 1.0
    text = ", ".join(f"{k} {v / total:.0%}" for k, v in sorted(votes.items(), key=lambda kv: -kv[1])[:3])
    return (max(letters, key=letters.__getitem__) if letters else ""), text


def box_gap(a: Box, b: Box) -> float:
    gap = np.maximum(0.0, np.maximum(a[0] - b[1], b[0] - a[1]))
    return float(np.linalg.norm(gap))


def group_boxes(boxes: list[Box], letters: list[str]) -> list[tuple[str, list[Box]]]:
    """Joins the brushes of one site: the same letter, or (with no letter) a brush near the site."""
    groups: list[tuple[str, list[Box]]] = []
    for box, letter in zip(boxes, letters, strict=True):
        if letter:
            target = next((g for g in groups if g[0] == letter), None)
        else:
            near = [(min(box_gap(box, b) for b in g[1]), i) for i, g in enumerate(groups)]
            near = [n for n in near if n[0] <= SITE_GAP]
            target = groups[min(near)[1]] if near else None
        if target is None:
            groups.append((letter, [box]))
        else:
            target[1].append(box)
    return groups


def group_centre(boxes: list[Box]) -> np.ndarray:
    """The centre of the brushes, weighted by their floor area."""
    centres = np.array([(b[0] + b[1]) / 2.0 for b in boxes])
    weights = np.array([max((b[1][0] - b[0][0]) * (b[1][1] - b[0][1]), 1.0) for b in boxes])
    return (centres * weights[:, None]).sum(axis=0) / weights.sum()


def find_markers(bsp: Bsp, nav: Nav, log: list[str]) -> list[Marker]:
    sites: list[Box] = []
    rescues: list[Box] = []
    escapes: list[Box] = []
    for ent in bsp.entities:
        cls = ent.get("classname", "")
        box = entity_box(bsp, ent) if cls in (
            "func_bomb_target", "info_bomb_target", "func_hostage_rescue", "info_hostage_rescue",
            "func_vip_safetyzone") else None
        if box is None:
            continue
        if cls in ("func_bomb_target", "info_bomb_target"):
            sites.append(box)
        elif cls == "func_vip_safetyzone":
            escapes.append(box)
        else:
            rescues.append(box)
    if not rescues and any(e.get("classname") == "hostage_entity" for e in bsp.entities):
        starts = [np.array([float(v) for v in e["origin"].split()[:3]])
                  for e in bsp.entities if e.get("classname") == "info_player_start" and "origin" in e]
        if starts:
            c = np.mean(starts, axis=0)
            rescues.append((c, c))
    markers: list[Marker] = []
    # Bomb site letters: from the nav place names in the site, else in entity order (as the bots do).
    letters = []
    for box in sites:
        letter, votes = site_letter(nav, box)
        letters.append(letter)
        c = (box[0] + box[1]) / 2.0
        log.append(f"  bomb site at {c[0]:.0f} {c[1]:.0f} {c[2]:.0f}: places [{votes}] -> {letter or '?'}")
    groups = group_boxes(sites, letters)
    used = {g[0] for g in groups if g[0]}
    free = (c for c in "ABCDEFGH" if c not in used)
    for letter, boxes in groups:
        markers.append(Marker(1, letter or next(free), *group_centre(boxes).tolist()))
    markers.sort(key=lambda m: m.label)
    markers.extend(Marker(2, "R", *group_centre(b).tolist()) for _, b in group_boxes(rescues, [""] * len(rescues)))
    markers.extend(Marker(3, "E", *group_centre(b).tolist()) for _, b in group_boxes(escapes, [""] * len(escapes)))
    return markers


# ---------------------------------------------------------------- output


def write_png(path: Path, rgba: np.ndarray) -> None:
    h, w, _ = rgba.shape
    raw = b"".join(b"\0" + rgba[y].tobytes() for y in range(h))

    def chunk(kind: bytes, body: bytes) -> bytes:
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    path.write_bytes(png)


def write_rad(path: Path, frame: Frame, bounds: tuple[float, float, float, float],
              splits: list[float], images: list[np.ndarray], markers: list[Marker]) -> int:
    blobs = [zlib.compress(img.tobytes(), 9) for img in images]
    head = RAD_MAGIC + struct.pack("<IIfff4fI", RAD_VERSION, frame.size, frame.x0, frame.y1, frame.upp,
                                   *bounds, len(images))
    levels = [-1e9, *splits]
    for z, blob in zip(levels, blobs, strict=True):
        head += struct.pack("<fI", z, len(blob))
    head += struct.pack("<I", len(markers))
    for m in markers:
        label = m.label.encode("latin-1")[:3].ljust(3, b"\0")
        head += struct.pack("<B3sfff", m.kind, label, m.x, m.y, m.z)
    body = head + b"".join(blobs)
    tmp = path.with_suffix(".rad.new")
    tmp.write_bytes(body)
    tmp.replace(path)
    return len(body)


# ---------------------------------------------------------------- icons


ICON_MAGIC = b"CSIC"
ICON_CELL = 128   # pixels of one icon cell in the atlas (64 points at scale 2)


def read_png(path: Path) -> np.ndarray:
    """An 8-bit RGBA PNG (no interlace) as an (h, w, 4) array."""
    data = path.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"{path.name}: not a PNG file")
    pos, idat = 8, b""
    w = h = 0
    while pos < len(data):
        length = struct.unpack_from(">I", data, pos)[0]
        kind = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + length]
        if kind == b"IHDR":
            w, h, depth, colour, _, _, interlace = struct.unpack(">IIBBBBB", body)
            if depth != 8 or colour != 6 or interlace:
                raise ValueError(f"{path.name}: not an 8-bit RGBA PNG")
        elif kind == b"IDAT":
            idat += body
        pos += 12 + length
    raw = zlib.decompress(idat)
    stride = w * 4
    out = np.zeros((h, stride), dtype=np.uint8)
    prev = np.zeros(stride, dtype=np.int32)
    for y in range(h):
        start = y * (stride + 1)
        kind = raw[start]
        if kind > 4:
            raise ValueError(f"{path.name}: unknown PNG filter type {kind} in row {y}")
        line = np.frombuffer(raw, dtype=np.uint8, count=stride, offset=start + 1).astype(np.int32)
        if kind == 0:
            cur = line
        elif kind == 2:
            cur = (line + prev) & 255
        else:
            cur = line.copy()
            for x in range(stride):
                a = int(cur[x - 4]) if x >= 4 else 0
                b = int(prev[x])
                c = int(prev[x - 4]) if x >= 4 else 0
                if kind == 1:
                    pred = a
                elif kind == 3:
                    pred = (a + b) // 2
                else:
                    pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                    pred = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                cur[x] = (int(cur[x]) + pred) & 255
        out[y] = cur
        prev = cur
    return out.reshape(h, w, 4)


def write_icons(png: Path, out: Path) -> str:
    """The icon atlas for the wrapper: premultiplied RGBA, zlib."""
    img = read_png(png).astype(np.float32)
    img[..., :3] *= img[..., 3:4] / 255.0
    pixels = np.clip(img + 0.5, 0, 255).astype(np.uint8)
    h, w, _ = pixels.shape
    blob = zlib.compress(pixels.tobytes(), 9)
    out.mkdir(parents=True, exist_ok=True)
    target = out / "icons.rad"
    tmp = target.with_suffix(".rad.new")
    tmp.write_bytes(ICON_MAGIC + struct.pack("<IIII", w, h, ICON_CELL, len(blob)) + blob)
    tmp.replace(target)
    return f"icons: {w}x{h} px, cell {ICON_CELL}, {len(blob) // 1024} KB"


# ---------------------------------------------------------------- main


def find_file(game: Path, name: str, ext: str) -> Path | None:
    for d in MAP_DIRS:
        p = game / d / f"{name}{ext}"
        if p.is_file():
            return p
    return None


def make_map(game: Path, name: str, out: Path, preview: Path | None, size: int, walk: bool) -> str:
    bsp_path = find_file(game, name, ".bsp")
    nav_path = None if walk else find_file(game, name, ".nav")
    if not bsp_path:
        return f"{name}: no BSP file"
    log: list[str] = [f"  bsp {bsp_path.relative_to(game)}, nav {nav_path.relative_to(game) if nav_path else 'none'}"]
    bsp = read_bsp(bsp_path)
    faces = world_faces(bsp)
    nav = read_nav(nav_path) if nav_path else walk_nav(bsp, faces, log)
    if nav is None:
        return "\n".join([f"{name}: no nav file, and no walk mesh", *log])
    grid = NavGrid(nav, NAV_XY_MARGIN)
    floors, water = classify(faces, grid)
    if not floors:
        return f"{name}: no reachable floor"
    pts = np.concatenate([f.points for f in floors])
    xmin, ymin = pts[:, 0].min(), pts[:, 1].min()
    xmax, ymax = pts[:, 0].max(), pts[:, 1].max()
    extent = max(xmax - xmin, ymax - ymin) + 2 * MARGIN_UNITS
    upp = max(extent / size, 1.0)
    n = math.ceil((extent / upp / 64.0) * 64)
    cx, cy = (xmin + xmax) / 2.0, (ymin + ymax) / 2.0
    frame = Frame(cx - n * upp / 2.0, cy + n * upp / 2.0, upp, n)

    splits = level_splits(floors, log)
    bounds_z = [-np.inf, *splits, np.inf]
    stack = floor_stack(frame, floors)
    images = []
    for i in range(len(bounds_z) - 1):
        zlo, zhi = bounds_z[i], bounds_z[i + 1]
        zbuf, nz, fid, dim = compose_level(stack, zlo, zhi)
        # Water: a water surface up to 128 units over the floor.
        wz, _, _ = raster_faces(frame, water, -np.inf, np.where(np.isfinite(zbuf), zbuf + 128.0, -np.inf))
        both = np.isfinite(wz) & np.isfinite(zbuf)
        rise = np.where(both, wz - np.where(both, zbuf, 0.0), -1.0)
        wet = both & (rise > 0.0) & (rise < 128.0)
        objects = raised_objects(zbuf, fid, upp)
        img = style_level(zbuf, nz, wet, objects, dim, upp)
        images.append(img)
        if preview:
            preview.mkdir(parents=True, exist_ok=True)
            write_png(preview / f"{name}_{i}.png", img)
    markers = find_markers(bsp, nav, log)
    out.mkdir(parents=True, exist_ok=True)
    nbytes = write_rad(out / f"{name}.rad", frame, (xmin, ymin, xmax, ymax), splits, images, markers)
    head = (f"{name}: {len(floors)} floors of {len(faces)} faces, {n}x{n} px at {upp:.2f} units, "
            f"{len(images)} level(s) {[f'{s:.0f}' for s in splits]}, {len(markers)} marker(s), "
            f"{nbytes // 1024} KB, places {len(nav.places)}")
    return "\n".join([head, *log])


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("maps", nargs="*")
    ap.add_argument("--game", type=Path, default=GAME)
    ap.add_argument("--out", type=Path)
    ap.add_argument("--preview", type=Path)
    ap.add_argument("--size", type=int, default=2048)
    ap.add_argument("--icons", type=Path, help="also write icons.rad from this atlas PNG")
    ap.add_argument("--walk", action="store_true", help="use the walk mesh also for maps with a .nav file")
    args = ap.parse_args()
    out = args.out or args.game / OUT_DIR
    if args.icons:
        print(write_icons(args.icons, out))
        if not args.maps:
            return 0
    names = args.maps
    if not names:
        seen = set()
        for d in MAP_DIRS:
            for p in sorted((args.game / d).glob("*.bsp")):
                seen.add(p.stem)
        names = sorted(seen)
    failed = 0
    for name in names:
        try:
            print(make_map(args.game, name, out, args.preview, args.size, args.walk), flush=True)
        except Exception as exc:  # one bad map must not stop the others  # noqa: BLE001
            failed += 1
            print(f"{name}: failed: {type(exc).__name__}: {exc}", flush=True)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
