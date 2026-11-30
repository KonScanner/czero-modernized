"""Offline check of bot_team_flash: fuse timing and throw solve.

Engine model (GoldSrc): each frame runs SV_RunThink (if nextthink <= time +
frametime, gpGlobals->time = nextthink), then SV_Physics_Toss: gravity first
(semi-implicit Euler), then the move. TumbleThink: nextthink = time + 0.1;
if dmgtime <= time, the next think pops (Detonate).
"""
import math
import random
import re
import sys
from pathlib import Path

THINK = 0.1
ARM_MARGIN = 0.05   # plugin_plan: dmgtime = now + tf - THINK - ARM_MARGIN
POP_SLACK = 0.001   # plugin_pop_delay: think < dmgtime - POP_SLACK
SMA = Path(__file__).resolve().parent.parent / "plugins/scripting/bot_team_flash.sma"


def check_constants():
    """The test copies plugin code: the constants of the copy must be the constants of the plugin."""
    src = SMA.read_text(encoding="utf-8")
    found = {
        "THINK_STEP": re.search(r"#define\s+THINK_STEP\s+([\d.]+)", src),
        "dmgtime margin": re.search(r"now \+ bestFuse - THINK_STEP - ([\d.]+)\)", src),
        "pop slack": re.search(r"while \(think < dmgtime - ([\d.]+)\)", src),
    }
    wanted = {"THINK_STEP": THINK, "dmgtime margin": ARM_MARGIN, "pop slack": POP_SLACK}
    bad = 0
    for name, m in found.items():
        ok = m is not None and abs(float(m.group(1)) - wanted[name]) < 1e-12
        bad += not ok
        print(f"{'PASS' if ok else 'FAIL'}: {name} in bot_team_flash.sma is {wanted[name]}"
              + ("" if ok else f" (found {m.group(1) if m else 'nothing'})"))
    return bad


def plugin_plan(now, think, start, point, fuse, g):
    steps = round((now + fuse - think) / THINK)
    tf = think + THINK * steps - now
    vel = [(p - s) / tf for p, s in zip(point, start)]
    vel[2] += 0.5 * g * tf
    dmgtime = now + tf - THINK - ARM_MARGIN
    return vel, dmgtime, tf


def plugin_pop_delay(now, think, dmgtime):
    think = max(think, now)
    while think < dmgtime - POP_SLACK:
        think += THINK
    return think + THINK - now


def run(frame, start, vel, dmgtime, t0, g):
    """Return (pop time, pop position) of the engine model."""
    pos = list(start)
    vel = list(vel)
    nextthink = t0 + THINK
    armed = False
    time = t0
    # The grenade is made during the frame at t0; physics runs in that frame.
    while True:
        if nextthink <= time + frame:
            think_time = nextthink
            if armed:
                return think_time - t0, pos
            nextthink = think_time + THINK
            if dmgtime <= think_time:
                armed = True
        vel[2] -= g * frame
        pos = [p + v * frame for p, v in zip(pos, vel)]
        time += frame


def main():
    g = 0.4 * 800.0
    random.seed(1)
    worst = 0.0
    fails = check_constants()
    for fps in (60, 100, 144):
        frame = 1.0 / fps
        for _ in range(200):
            t0 = random.uniform(10, 100)
            start = [0.0, 0.0, 64.0]
            point = [random.uniform(200, 900), random.uniform(-300, 300), random.uniform(0, 250)]
            fuse = random.choice((1.6, 1.4, 1.8, 1.2))
            vel, dmgtime, tf = plugin_plan(t0, t0 + THINK, start, point, fuse, g)
            pop_t, pop_pos = run(frame, start, vel, dmgtime, t0, g)
            err = math.dist(pop_pos, point)
            worst = max(worst, err)
            # The think runs before the move in its frame: up to one frame of travel.
            limit = math.hypot(*vel) * frame + 4.0
            if abs(pop_t - tf) > 1e-4 or err > limit:
                fails += 1
                print(f"FAIL fps {fps}: planned {tf:.3f} s, popped {pop_t:.3f} s, {err:.1f} units off")
        print(f"fps {fps}: 200 throws, worst pop error so far {worst:.1f} units")

    # The natural fuse (stock dmgtime = now + 1.5) and pop_delay agree.
    for fps in (60, 144):
        t0 = 37.123
        pop_t, _ = run(1.0 / fps, [0, 0, 0], [0, 0, 0], t0 + 1.5, t0, g)
        pred = plugin_pop_delay(t0, t0 + THINK, t0 + 1.5)
        ok = abs(pop_t - pred) < 1e-4
        fails += not ok
        print(f"{'PASS' if ok else 'FAIL'}: stock fuse at {fps} fps pops at {pop_t:.3f} s, plugin predicts {pred:.3f} s")

    print("TEST PASSED" if not fails else f"TEST FAILED ({fails})")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
