"""CS2/CS:GO recoil pattern generator and spray simulator.

Ports CCSWeaponInfo::GenerateRecoilTable, CUniformRandomStream (vstdlib),
CCSPlayer::KickBack and CCSGameMovement::DecayAimPunchAngle from the CS:GO
source. Weapon values come from CS2 scripts/weapons.vdata.

Usage: python3 -I cs2_recoil.py weapons.vdata OUTDIR weapon_mp9 [weapon_ak47 ...]
Writes OUTDIR/<weapon>.png (spray plot), prints the per-shot table.
"""
import math
import struct
import sys
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import vdata

IA, IM, IQ, IR, NTAB = 16807, 2147483647, 127773, 2836, 32
NDIV = 1 + (IM - 1) // NTAB
AM = 1.0 / IM
RNMX = 1.0 - 1.2e-7

TICK = 1.0 / 64.0
SUPPRESSION_SHOTS = 4
SUPPRESSION_FACTOR = 0.75
RECOIL_VARIANCE = 0.55
DECAY_EXP = 8.0
DECAY_LIN = 18.0
VEL_DECAY = 4.5
RECOIL_SCALE = 2.0
VIEW_TRACKING = 0.45


def c_div(a, b):
    q = abs(a) // abs(b)
    return q if (a >= 0) == (b >= 0) else -q


def i32(v):
    v &= 0xFFFFFFFF
    return v - 0x100000000 if v & 0x80000000 else v


class UniformRandomStream:
    def __init__(self, seed):
        self.idum = seed if seed < 0 else -seed
        self.iy = 0
        self.iv = [0] * NTAB

    def _step(self):
        k = c_div(self.idum, IQ)
        self.idum = i32(IA * (self.idum - k * IQ) - IR * k)
        if self.idum < 0:
            self.idum += IM

    def next_int(self):
        if self.idum <= 0 or not self.iy:
            self.idum = max(-self.idum, 1)
            for j in range(NTAB + 7, -1, -1):
                self._step()
                if j < NTAB:
                    self.iv[j] = self.idum
            self.iy = self.iv[0]
        self._step()
        j = self.iy // NDIV
        j &= NTAB - 1
        self.iy = self.iv[j]
        self.iv[j] = self.idum
        return self.iy

    def random_float(self, lo, hi):
        fl = AM * self.next_int()
        fl = min(fl, RNMX)
        # The C++ code computes in float; round through float32 to match.
        fl = struct.unpack("<f", struct.pack("<f", fl))[0]
        return fl * (hi - lo) + lo


def lerp(t, a, b):
    return a + (b - a) * t


def recoil_table(w, size=64):
    rnd = UniformRandomStream(w["seed"])
    table = []
    angle = magnitude = 0.0
    for j in range(size):
        a_new = w["angle"] + rnd.random_float(-w["angle_var"], w["angle_var"])
        m_new = w["mag"] + rnd.random_float(-w["mag_var"], w["mag_var"])
        if w["auto"] and j > 0:
            angle = lerp(RECOIL_VARIANCE, angle, a_new)
            magnitude = lerp(RECOIL_VARIANCE, magnitude, m_new)
        else:
            angle, magnitude = a_new, m_new
        if w["auto"] and j < SUPPRESSION_SHOTS:
            magnitude *= lerp(j / SUPPRESSION_SHOTS, SUPPRESSION_FACTOR, 1.0)
        table.append((angle, magnitude))
    return table


def hybrid_decay(v, f_exp, f_lin, dt):
    s = math.exp(-f_exp * dt)
    v = [v[0] * s, v[1] * s]
    mag = math.hypot(*v)
    lin = f_lin * dt
    if mag > lin:
        return [c * (1.0 - lin / mag) for c in v]
    return [0.0, 0.0]


def simulate_spray(w, shots):
    """Return the bullet offsets (pitch, yaw) in degrees, before spread."""
    table = recoil_table(w)
    punch, vel = [0.0, 0.0], [0.0, 0.0]   # [pitch, yaw]
    t, next_shot, fired, out = 0.0, 0.0, 0, []
    while fired < shots:
        if t + 1e-9 >= next_shot:
            out.append((punch[0] * RECOIL_SCALE, punch[1] * RECOIL_SCALE))
            angle, mag = table[fired % 64]
            vel[1] += -math.sin(math.radians(angle)) * mag
            vel[0] += -math.cos(math.radians(angle)) * mag
            fired += 1
            next_shot += w["cycle"]
        punch = hybrid_decay(punch, DECAY_EXP, DECAY_LIN, TICK)
        punch = [p + v * TICK * 0.5 for p, v in zip(punch, vel)]
        s = math.exp(TICK * -VEL_DECAY)
        vel = [v * s for v in vel]
        punch = [p + v * TICK * 0.5 for p, v in zip(punch, vel)]
        t += TICK
    return table, out


def parse_vdata(text, weapon, mode=0):
    """Weapon values for one weapon mode (0 = primary, 1 = alternate). TEXT is the weapons.vdata text."""
    block = vdata.weapon_block(text, weapon)

    def num(key, **kw):
        return vdata.number(block, key, mode, **kw)

    return {
        "name": weapon,
        "seed": int(num("m_nRecoilSeed")),
        "angle": num("m_flRecoilAngle"),
        "angle_var": num("m_flRecoilAngleVariance"),
        "mag": num("m_flRecoilMagnitude"),
        "mag_var": num("m_flRecoilMagnitudeVariance"),
        "cycle": num("m_flCycleTime"),
        "auto": vdata.flag(block, "m_bIsFullAuto"),
        "clip": int(num("m_iMaxClip1", default=0) or 30),
    }


def write_png(path, pts, w=420, h=560):
    img = bytearray(b"\xff" * (w * h * 3))

    def dot(x, y, r, col):
        for dy in range(-r, r + 1):
            for dx in range(-r, r + 1):
                if dx * dx + dy * dy <= r * r and 0 <= x + dx < w and 0 <= y + dy < h:
                    o = ((y + dy) * w + x + dx) * 3
                    img[o:o + 3] = bytes(col)

    ys = [-p for p, _ in pts]
    xs = [-yw for _, yw in pts]   # positive yaw turns left; screen x grows right
    span = max(max(map(abs, xs)) * 2, max(ys) - min(ys), 1e-3)
    scale = min((w - 40) / span, (h - 60) / span)
    ox, oy = w // 2, h - 30
    for i in range(0, h, 4):
        o = (i * w + ox) * 3
        img[o:o + 3] = b"\xcc\xcc\xcc"
    for i, (x, y) in enumerate(zip(xs, ys)):
        shade = int(200 * i / max(len(xs) - 1, 1))
        dot(int(ox + x * scale), int(oy - y * scale), 4, (shade, 40, 255 - shade))
    raw = b"".join(b"\x00" + bytes(img[r * w * 3:(r + 1) * w * 3]) for r in range(h))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def main() -> int:
    if len(sys.argv) < 4:
        print(__doc__.strip().splitlines()[-2], file=sys.stderr)
        return 2
    text = vdata.read_text(sys.argv[1])
    outdir = sys.argv[2]
    for name in sys.argv[3:]:
        w = parse_vdata(text, name)
        table, pts = simulate_spray(w, w["clip"])
        print(f"== {name}: {w}")
        for i, ((a, m), (p, y)) in enumerate(zip(table, pts)):
            print(f"{i:2d} angle={a:8.3f} mag={m:7.3f}  bullet pitch={p:8.3f} yaw={y:8.3f}")
        write_png(f"{outdir}/{name}.png", pts)
    return 0


if __name__ == "__main__":
    sys.exit(main())
