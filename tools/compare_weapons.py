"""Compare CZ (ReGameDLL source) weapon values with CS2 (weapons.vdata).

Usage: python3 -I compare_weapons.py SRC_DIR WEAPONS_VDATA
SRC_DIR holds weapons.h and wpn/wpn_<name>.cpp from ReGameDLL.
Prints one Markdown table row per weapon.
"""
import collections
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import vdata

# CZ weapon, ReGameDLL constant prefix, CS2 weapon shown by the CS:GO pack
WEAPONS = [
    ("ak47", "AK47", "weapon_ak47"),
    ("m4a1", "M4A1", "weapon_m4a1_silencer"),
    ("galil", "GALIL", "weapon_galilar"),
    ("famas", "FAMAS", "weapon_famas"),
    ("aug", "AUG", "weapon_aug"),
    ("sg552", "SG552", "weapon_sg556"),
    ("awp", "AWP", "weapon_awp"),
    ("scout", "SCOUT", "weapon_ssg08"),
    ("g3sg1", "G3SG1", "weapon_g3sg1"),
    ("sg550", "SG550", "weapon_scar20"),
    ("mp5navy", "MP5N", "weapon_mp5sd"),
    ("tmp", "TMP", "weapon_mp9"),
    ("ump45", "UMP45", "weapon_ump45"),
    ("p90", "P90", "weapon_p90"),
    ("mac10", "MAC10", "weapon_mac10"),
    ("m3", "M3", "weapon_nova"),
    ("xm1014", "XM1014", "weapon_xm1014"),
    ("m249", "M249", "weapon_m249"),
    ("glock18", "GLOCK18", "weapon_glock"),
    ("usp", "USP", "weapon_usp_silencer"),
    ("p228", "P228", "weapon_p250"),
    ("deagle", "DEAGLE", "weapon_deagle"),
    ("elite", "ELITE", "weapon_elite"),
    ("fiveseven", "FIVESEVEN", "weapon_fiveseven"),
]

# Constant prefix differences between weapons.h and weapontype.h.
PREFIX_ALIAS = {"MP5N": "MP5NAVY"}

# Cycle times that the Fire() call does not pass as a literal (unzoomed
# AUG/SG552, FAMAS full auto, shotgun pump times in WeaponIdle/PrimaryAttack).
CYCLE_OVERRIDE = {"FAMAS": 0.0825, "AUG": 0.0825, "SG552": 0.0825, "M3": 0.875, "XM1014": 0.25}

# CBasePlayer::TakeDamage: health part = damage * 0.5 * multiplier.
CZ_ARMOR_MULT = {
    "AUG": 1.4, "M4A1": 1.4, "AWP": 1.95, "G3SG1": 1.65, "SG550": 1.45,
    "M249": 1.5, "ELITE": 1.05, "DEAGLE": 1.5, "GLOCK18": 1.05,
    "FIVESEVEN": 1.5, "P90": 1.5, "MAC10": 0.95, "P228": 1.25, "SCOUT": 1.7,
    "FAMAS": 1.4, "SG552": 1.4, "GALIL": 1.55, "AK47": 1.55,
}


def cz_values(src, prefix, name):
    header = Path(f"{src}/weapons.h").read_text(encoding="utf-8")
    header += Path(f"{src}/weapontype.h").read_text(encoding="utf-8")

    def const(key):
        for pre in (prefix, PREFIX_ALIAS.get(prefix, prefix)):
            m = re.search(rf"\b{pre}_{key}\s*=\s*([\d.]+)", header)
            if m:
                return float(m.group(1))
        return None

    cpp = Path(f"{src}/wpn/wpn_{name}.cpp").read_text(encoding="utf-8")
    cycles = re.findall(r"Fire\([^;]*?,\s*([\d.]+)f?\s*,\s*(?:TRUE|FALSE|true|false)\s*\)", cpp)
    cycle = collections.Counter(cycles).most_common(1)[0][0] if cycles else "?"
    cycle = CYCLE_OVERRIDE.get(prefix, cycle)
    return {
        "damage": const("DAMAGE"),
        "range": const("RANGE_MODIFER"),
        "reload": const("RELOAD_TIME"),
        "speed": const("MAX_SPEED"),
        "clip": const("MAX_CLIP"),
        "price": const("PRICE"),
        "cycle": float(cycle) if cycle != "?" else None,
        "armor": CZ_ARMOR_MULT.get(prefix, 1.0),
    }


def cs2_values(text, weapon):
    """CS2 values of one weapon from the weapons.vdata text. A key that is missing raises KeyError."""
    block = vdata.weapon_block(text, weapon)

    def num(key, optional=False):
        return vdata.number(block, key, 0, default=None if optional else vdata.REQUIRED)

    return {
        "damage": num("m_nDamage"),
        "range": num("m_flRangeModifier"),
        "reload": num("m_flDisallowAttackAfterReloadStartDuration"),
        "speed": num("m_flMaxSpeed"),
        "clip": num("m_iMaxClip1"),
        "price": num("m_nPrice"),
        "cycle": num("m_flCycleTime"),
        "armor": num("m_flArmorRatio"),
        "award": num("m_nKillAward"),
        "pellets": num("m_nNumBullets", optional=True),
    }


def fmt(v, digits=2):
    if v is None:
        return "?"
    return f"{v:.0f}" if float(v).is_integer() else f"{v:.{digits}f}"


def pair(a, b, digits=2):
    flag = "" if a is not None and b is not None and abs(a - b) < 1e-6 else " ≠"
    return f"{fmt(a, digits)} → {fmt(b, digits)}{flag}"


def main():
    if len(sys.argv) != 3:
        print(__doc__.strip().splitlines()[2], file=sys.stderr)
        return 2
    src = sys.argv[1]
    text = vdata.read_text(sys.argv[2])
    print("| CZ (pack name) | damage | armor pen. | range mod. | RPM | magazine | reload s | speed | price | kill $ |")
    print("|---|---|---|---|---|---|---|---|---|---|")
    for name, prefix, cs2name in WEAPONS:
        cz = cz_values(src, prefix, name)
        go = cs2_values(text, cs2name)
        cz_pen = cz["armor"] * 50.0
        go_pen = go["armor"] * 50.0 if go["armor"] is not None else None
        cz_rpm = 60.0 / cz["cycle"] if cz["cycle"] else None
        go_rpm = 60.0 / go["cycle"] if go["cycle"] else None
        label = f"{name} ({cs2name.replace('weapon_', '')})"
        dmg = pair(cz["damage"], go["damage"], 0)
        if go["pellets"] and go["pellets"] > 1:
            dmg += f" ×{go['pellets']:.0f}"
        print(f"| {label} | {dmg} | {pair(cz_pen, go_pen, 0)}% | {pair(cz['range'], go['range'])} | "
              f"{pair(cz_rpm, go_rpm, 0)} | {pair(cz['clip'], go['clip'], 0)} | {pair(cz['reload'], go['reload'])} | "
              f"{pair(cz['speed'], go['speed'], 0)} | {pair(cz['price'], go['price'], 0)} | {pair(300.0, go['award'], 0)} |")
    return 0


if __name__ == "__main__":
    sys.exit(main())
