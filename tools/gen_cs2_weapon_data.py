"""Generate cs2_weapon_data.inc for the cs2_weapons AMXX plugin.

Usage: python3 -I gen_cs2_weapon_data.py WEAPONS_VDATA OUT_INC

CS2 values and recoil tables come from scripts/weapons.vdata. CZ damage,
range modifier, armor multiplier and spread formulas come from the
ReGameDLL source (weapons.h, player.cpp, wpn_shared/*.cpp).
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import cs2_recoil
import vdata
from gen_crosshair_data import TABLE_SIZE

# CSW ids from amxconst.inc
CSW = {
    "p228": 1, "scout": 3, "xm1014": 5, "mac10": 7, "aug": 8, "elite": 10,
    "fiveseven": 11, "ump45": 12, "sg550": 13, "galil": 14, "famas": 15,
    "usp": 16, "glock18": 17, "awp": 18, "mp5navy": 19, "m249": 20, "m3": 21,
    "m4a1": 22, "tmp": 23, "g3sg1": 24, "deagle": 26, "sg552": 27, "ak47": 28,
    "p90": 30,
}

# Spread formula types of the CZ PrimaryAttack code.
NONE, LINEAR, INVERSE = 0, 1, 2

# name: CS2 weapon, CZ damage, CZ damage alt, CZ range, CZ range alt,
#       CZ armor multiplier, shotgun, spread type,
#       spread per state (air, move, duck, stand) as (a, b) for LINEAR
#       (spread = a + b * accuracy) or k for INVERSE (spread = k * (1 - acc)),
#       alternative spread table (CZ state of CS2 mode 1) or None,
#       move threshold (2D speed above it = moving)
# "alt" is the CZ state that matches CS2 weapon mode 1: M4A1/USP with the
# silencer, FAMAS/Glock in burst mode, scoped AUG/SG552/snipers.
# CS2 mode 1 of the M4A1-S and the USP-S is the silenced gun: it has the lower
# spread, fire inaccuracy and recoil (USP-S 0.0015/0.052/23 against
# 0.0025/0.071/29). Thus the "alt" values of these two guns are the CZ
# silenced values.
CZ = {
    "ak47": ("weapon_ak47", 36, 36, 0.98, 0.98, 1.55, False, LINEAR,
             ((0.04, 0.4), (0.04, 0.07), (0.0, 0.0275), (0.0, 0.0275)), None, 140),
    # Mode 0 = CZ without silencer, mode 1 = CZ silenced (the default).
    "m4a1": ("weapon_m4a1_silencer", 32, 33, 0.97, 0.95, 1.4, False, LINEAR,
             ((0.035, 0.4), (0.035, 0.07), (0.0, 0.02), (0.0, 0.02)),
             ((0.035, 0.4), (0.035, 0.07), (0.0, 0.025), (0.0, 0.025)), 140),
    "galil": ("weapon_galilar", 30, 30, 0.98, 0.98, 1.55, False, LINEAR,
              ((0.04, 0.3), (0.04, 0.07), (0.0, 0.0375), (0.0, 0.0375)), None, 140),
    "famas": ("weapon_famas", 30, 30, 0.96, 0.96, 1.4, False, LINEAR,
              ((0.03, 0.3), (0.03, 0.07), (0.0, 0.02), (0.0, 0.02)), None, 140),
    "aug": ("weapon_aug", 32, 32, 0.96, 0.96, 1.4, False, LINEAR,
            ((0.035, 0.4), (0.035, 0.07), (0.0, 0.02), (0.0, 0.02)), None, 140),
    "sg552": ("weapon_sg556", 33, 33, 0.955, 0.955, 1.4, False, LINEAR,
              ((0.035, 0.45), (0.035, 0.075), (0.0, 0.02), (0.0, 0.02)), None, 140),
    "m249": ("weapon_m249", 32, 32, 0.97, 0.97, 1.5, False, LINEAR,
             ((0.045, 0.5), (0.045, 0.095), (0.0, 0.03), (0.0, 0.03)), None, 140),
    "mp5navy": ("weapon_mp5sd", 26, 26, 0.84, 0.84, 1.0, False, LINEAR,
                ((0.0, 0.2), (0.0, 0.04), (0.0, 0.04), (0.0, 0.04)), None, 99999),
    "tmp": ("weapon_mp9", 20, 20, 0.85, 0.85, 1.0, False, LINEAR,
            ((0.0, 0.25), (0.0, 0.03), (0.0, 0.03), (0.0, 0.03)), None, 99999),
    "ump45": ("weapon_ump45", 30, 30, 0.82, 0.82, 1.0, False, LINEAR,
              ((0.0, 0.24), (0.0, 0.04), (0.0, 0.04), (0.0, 0.04)), None, 99999),
    "p90": ("weapon_p90", 21, 21, 0.885, 0.885, 1.5, False, LINEAR,
            ((0.0, 0.3), (0.0, 0.115), (0.0, 0.045), (0.0, 0.045)), None, 170),
    "mac10": ("weapon_mac10", 29, 29, 0.82, 0.82, 0.95, False, LINEAR,
              ((0.0, 0.375), (0.0, 0.03), (0.0, 0.03), (0.0, 0.03)), None, 99999),
    "glock18": ("weapon_glock", 25, 25, 0.75, 0.75, 1.05, False, INVERSE,
                (1.0, 0.165, 0.075, 0.1), (1.2, 0.185, 0.095, 0.3), 0),
    "usp": ("weapon_usp_silencer", 34, 30, 0.79, 0.79, 1.0, False, INVERSE,
            (1.2, 0.225, 0.08, 0.1), (1.3, 0.25, 0.125, 0.15), 0),
    "p228": ("weapon_p250", 32, 32, 0.8, 0.8, 1.25, False, INVERSE,
             (1.5, 0.255, 0.075, 0.15), None, 0),
    "deagle": ("weapon_deagle", 54, 54, 0.81, 0.81, 1.5, False, INVERSE,
               (1.5, 0.25, 0.115, 0.13), None, 0),
    "elite": ("weapon_elite", 36, 36, 0.75, 0.75, 1.05, False, INVERSE,
              (1.3, 0.175, 0.08, 0.1), None, 0),
    "fiveseven": ("weapon_fiveseven", 20, 20, 0.885, 0.885, 1.5, False, INVERSE,
                  (1.5, 0.255, 0.075, 0.15), None, 0),
    # Snipers: CZ spread is a constant, so the plugin keeps the CZ spread.
    "awp": ("weapon_awp", 115, 115, 0.99, 0.99, 1.95, False, NONE, None, None, 0),
    "scout": ("weapon_ssg08", 75, 75, 0.98, 0.98, 1.7, False, NONE, None, None, 0),
    "g3sg1": ("weapon_g3sg1", 80, 80, 0.98, 0.98, 1.65, False, NONE, None, None, 0),
    "sg550": ("weapon_scar20", 70, 70, 0.98, 0.98, 1.45, False, NONE, None, None, 0),
    # Shotguns: CZ pellet damage is (1 - fraction) * 20; the plugin sets the
    # CS2 pellet damage per pellet. CZ pellet cone stays.
    "m3": ("weapon_nova", 20, 20, 1.0, 1.0, 1.0, True, NONE, None, None, 0),
    "xm1014": ("weapon_xm1014", 20, 20, 1.0, 1.0, 1.0, True, NONE, None, None, 0),
}


# CZ cycle times (flCycleTime of the Fire call): mode 0, mode 1.
# Mode 1 = zoomed for AUG/SG552; burst modes keep the CZ timing.
CZ_CYCLE = {
    "ak47": (0.0955, 0.0955), "m4a1": (0.0875, 0.0875), "galil": (0.0875, 0.0875),
    "famas": (0.0825, 0.0825), "aug": (0.0825, 0.135), "sg552": (0.0825, 0.135),
    "m249": (0.1, 0.1), "mp5navy": (0.075, 0.075), "tmp": (0.07, 0.07),
    "ump45": (0.1, 0.1), "p90": (0.066, 0.066), "mac10": (0.07, 0.07),
    "glock18": (0.2, 0.5), "usp": (0.225, 0.225), "p228": (0.2, 0.2),
    "deagle": (0.3, 0.3), "elite": (0.2, 0.2), "fiveseven": (0.2, 0.2),
    "awp": (1.45, 1.45), "scout": (1.25, 1.25), "g3sg1": (0.25, 0.25),
    "sg550": (0.25, 0.25), "m3": (0.875, 0.875), "xm1014": (0.25, 0.25),
}


def pair(block, key, default=vdata.REQUIRED):
    return vdata.number(block, key, 0, default), vdata.number(block, key, 1, default)


def one(block, key, default=vdata.REQUIRED):
    return vdata.number(block, key, 0, default)


def fl(v):
    s = f"{v:.6f}".rstrip("0")
    return s + "0" if s.endswith(".") else s


def main():
    if len(sys.argv) != 3:
        print(__doc__.strip().splitlines()[2], file=sys.stderr)
        return 2
    out = sys.argv[2]
    text = vdata.read_text(sys.argv[1])

    n = TABLE_SIZE
    fields = {k: [None] * n for k in (
        "has", "shotgun", "fullauto", "pellets", "dmg", "armor", "range", "hs", "cycle",
        "speed0", "speed1", "spread0", "spread1", "stand0", "stand1", "crouch0", "crouch1",
        "move0", "move1", "jump0", "jump1", "jumpinit", "ladder0", "ladder1", "fire0", "fire1",
        "recstand", "reccrouch", "recstandf", "reccrouchf", "transstart", "transend",
        "czdmg0", "czdmg1", "czrange0", "czrange1", "czarmor", "sptype", "movethr",
        "czcycle0", "czcycle1")}
    czsp = [[0.0] * 16 for _ in range(n)]   # [mode][state][a,b] flattened: mode*8 + state*2 + i
    tables = [[[(0.0, 0.0)] * 64 for _ in range(n)] for _ in range(2)]   # [mode][csw]

    for name, spec in CZ.items():
        (cs2name, czd0, czd1, czr0, czr1, czarm, shotgun, sptype, sp0, sp1, thr) = spec
        i = CSW[name]
        b = vdata.weapon_block(text, cs2name)
        f = fields
        f["has"][i] = 1
        f["shotgun"][i] = 1 if shotgun else 0
        f["fullauto"][i] = 1 if vdata.flag(b, "m_bIsFullAuto") else 0
        f["pellets"][i] = int(one(b, "m_nNumBullets", 1))
        f["dmg"][i] = one(b, "m_nDamage")
        f["armor"][i] = one(b, "m_flArmorRatio")
        f["range"][i] = one(b, "m_flRangeModifier")
        f["hs"][i] = one(b, "m_flHeadshotMultiplier", 4.0)
        f["cycle"][i] = one(b, "m_flCycleTime")
        for key, field in (("m_flMaxSpeed", "speed"), ("m_flSpread", "spread"),
                           ("m_flInaccuracyStand", "stand"), ("m_flInaccuracyCrouch", "crouch"),
                           ("m_flInaccuracyMove", "move"), ("m_flInaccuracyJump", "jump"),
                           ("m_flInaccuracyLadder", "ladder"), ("m_flInaccuracyFire", "fire")):
            a0, a1 = pair(b, key)
            f[field + "0"][i], f[field + "1"][i] = a0, a1
        f["jumpinit"][i] = one(b, "m_flInaccuracyJumpInitial")
        f["recstand"][i] = one(b, "m_flRecoveryTimeStand")
        f["reccrouch"][i] = one(b, "m_flRecoveryTimeCrouch")
        f["recstandf"][i] = one(b, "m_flRecoveryTimeStandFinal", -1.0)
        f["reccrouchf"][i] = one(b, "m_flRecoveryTimeCrouchFinal", -1.0)
        f["transstart"][i] = one(b, "m_nRecoveryTransitionStartBullet")
        f["transend"][i] = one(b, "m_nRecoveryTransitionEndBullet")
        f["czdmg0"][i], f["czdmg1"][i] = czd0, czd1
        f["czrange0"][i], f["czrange1"][i] = czr0, czr1
        f["czarmor"][i] = czarm
        f["sptype"][i] = sptype
        f["movethr"][i] = thr
        f["czcycle0"][i], f["czcycle1"][i] = CZ_CYCLE[name]
        for mode, sp in enumerate((sp0, sp1 or sp0)):
            if sp is None:
                continue
            for state in range(4):
                if sptype == LINEAR:
                    czsp[i][mode * 8 + state * 2] = sp[state][0]
                    czsp[i][mode * 8 + state * 2 + 1] = sp[state][1]
                elif sptype == INVERSE:
                    czsp[i][mode * 8 + state * 2] = sp[state]

        for mode in range(2):
            w = cs2_recoil.parse_vdata(text, cs2name, mode)
            tables[mode][i] = cs2_recoil.recoil_table(w)

    lines = ["// Generated by gen_cs2_weapon_data.py from CS2 scripts/weapons.vdata",
             "// (SteamDB GameTracking-CS2) and the ReGameDLL source. Do not edit.",
             "// Arrays are indexed by CSW_* id. Suffix 0/1 = CS2 weapon mode 0/1.", ""]
    for key, vals in fields.items():
        is_int = key in ("has", "shotgun", "fullauto", "pellets", "sptype", "transstart", "transend")
        if is_int:
            body = ", ".join(str(int(v or 0)) for v in vals)
            lines.append(f"stock const g_{key}[{n}] = {{ {body} }};")
        else:
            body = ", ".join(fl(v or 0.0) for v in vals)
            lines.append(f"stock const Float:g_{key}[{n}] = {{ {body} }};")
    lines.append("")
    lines.append("// CZ spread formula coefficients: [csw][mode * 8 + state * 2 + (0 = a or k, 1 = b)],")
    lines.append("// state 0 = air, 1 = moving, 2 = crouched, 3 = standing.")
    lines.append(f"stock const Float:g_czspread[{n}][16] =")
    lines.append("{")
    lines.append(",\n".join("\t{ " + ", ".join(fl(v) for v in row) + " }" for row in czsp))
    lines.append("};")
    lines.append("")
    for mode in range(2):
        lines.append(f"// Recoil pattern tables of weapon mode {mode}: [csw][shot][0 = angle, 1 = magnitude]")
        lines.append(f"stock const Float:g_recoil{mode}[{n}][64][2] =")
        lines.append("{")
        rows = []
        for t in tables[mode]:
            rows.append("\t{\n" + ",\n".join(f"\t\t{{ {fl(a)}, {fl(m)} }}" for a, m in t) + "\n\t}")
        lines.append(",\n".join(rows))
        lines.append("};")
        lines.append("")
    Path(out).write_text("\n".join(lines))

    for name in CZ:
        i = CSW[name]
        print(f"{name:10s} cs2 dmg={fields['dmg'][i]:5.0f} armor={fields['armor'][i]:.3f} range={fields['range'][i]:.3f} "
              f"hs={fields['hs'][i]:.2f} cycle={fields['cycle'][i]:.4f} speed={fields['speed0'][i]:.0f}/{fields['speed1'][i]:.0f} "
              f"auto={fields['fullauto'][i]} pellets={fields['pellets'][i]} stand={fields['stand0'][i]:.4f}/{fields['stand1'][i]:.4f}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
