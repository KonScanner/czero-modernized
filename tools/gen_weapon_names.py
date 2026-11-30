"""Add the CS2 gun name after each CZ gun name in the CZ text files.

Usage: python3 -I gen_weapon_names.py HALF_LIFE_DIR [--no-prices]

Reads the stock czero/resource/czero_english.txt (UTF-16) and czero/titles.txt
and writes copies to czero_addon/, which the game reads before czero/:
"CV-47" becomes "CV-47 (AK-47)". The Steam files stay unchanged. The output
is the same for the same input, so the script can run again after a game update.

It also sets the buy menu price labels to the CS2 prices of the cs2_prices
plugin (--no-prices keeps the stock labels).
"""

import os
import re
import sys
from pathlib import Path

# CZ name pattern -> CS2 name. The CS2 names agree with the guns that
# gen_cs2_weapon_data.py uses for the CZ guns. MAC-10 and M249 have the same
# name in CZ and CS2, so they stay.
NAMES = [
    (r"9x19mm(?: sidearm)?", "Glock-18"),
    (r"K&[MK] \.45(?: tactical)?", "USP-S"),
    (r"228 compact", "P250"),
    (r"night hawk(?: \.50C)?", "Desert Eagle"),
    (r"(?:ES )?five-seven", "Five-SeveN"),
    (r"\.40 dual elites", "Dual Berettas"),
    (r"(?:leone )?12 (?:gauge|guage)(?: super)?", "Nova"),
    (r"leone YG1265(?: auto shotgun)?", "XM1014"),
    (r"schmidt (?:machine pistol|MP\b)", "MP9"),
    (r"K&M sub-?machine ?gun", "MP5-SD"),
    (r"K&M UMP45", "UMP-45"),
    (r"ES C90", "P90"),
    (r"clarion 5\.56", "FAMAS"),
    (r"schmidt scout", "SSG 08"),
    (r"maverick M4A1 carbine", "M4A1-S"),
    (r"bullpup", "AUG"),
    (r"krieg 550(?: commando)?", "SCAR-20"),
    (r"krieg 552(?: commando)?", "SG 553"),
    (r"magnum sniper rifle", "AWP"),
    (r"IDF defender", "Galil AR"),
    (r"CV-47", "AK-47"),
    (r"D3/AU-1", "G3SG1"),
]
PATTERN = re.compile("|".join(f"({p})" for p, _ in NAMES), re.IGNORECASE)

# Localization keys that show a gun name. Other keys (for example the
# ".338 LAPUA MAGNUM" calibre) stay.
KEYS = re.compile(
    r"^(Cstrike_(Glock18|USP45|P228|DesertEagle|FiveSeven|Elites|m3|xm1014|Tmp|MP5"
    r"|UMP45|P90|Famas|Scout_CT|Scout_TER|M4A1|Aug|SG550|SG552|AWP_CT|AWP_TER|Galil"
    r"|AK47|G3SG1)"
    r"|Cstrike_TitlesTXT_(AK47|ArcticWarfareMagnum|Aug|Beretta96G|DesertEagle|ESC90"
    r"|ESFiveSeven|FNP90|Famas|FiveSeven|G3SG1|Galil|Glock18|KM45Tactical|KMUMP45"
    r"|Krieg550|Krieg552|Leone12|M4A1|NightHawk|P228|SG550|SG552|SchmidtMP|Scout"
    r"|Sidearm9X19mm|Super90|UMP45|USP45|XM1014|mp5navy|tmp|TRAINING\d+)"
    r"|Career_Weapon_\w+|Cstrike_Tutor_Hint_\d+)$",
    re.IGNORECASE,
)
# Price labels (key -> CS2 price) for the cs2_prices plugin.
PRICES = {
    "cstrike_glockprice": 200, "cstrike_usp45price": 200, "cstrike_p228price": 300,
    "cstrike_deserteagleprice": 700, "cstrike_fivesevenprice": 500, "cstrike_elitesprice": 300,
    "cstrike_ak47price": 2700, "cstrike_m4a1price": 2900, "cstrike_kevlarprice": 600,
}
PRICE = re.compile(r"\$\d+")
ENTRY = re.compile(r'^(\s*"([^"]+)"\s+")(.*)$', re.DOTALL)
MARK = " ("


def add_names(text: str) -> str:
    def repl(m: re.Match[str]) -> str:
        cz = m.group(0)
        cs2 = NAMES[m.lastindex - 1][1]
        # Do not add the name twice (the input is already converted).
        if (
            text[m.end() : m.end() + len(MARK) + len(cs2)].lower()
            == f"{MARK}{cs2}".lower()
        ):
            return cz
        return f"{cz} ({cs2.upper() if cz.isupper() else cs2})"

    return PATTERN.sub(repl, text)


def convert_localization(src: str, prices: bool = True) -> str:
    out, key_open = [], None
    for line in src.splitlines(keepends=True):
        if key_open is not None:
            # Continuation of a multi-line value.
            out.append(add_names(line) if key_open else line)
            if line.rstrip("\r\n").endswith('"'):
                key_open = None
            continue
        m = ENTRY.match(line)
        if not m:
            out.append(line)
            continue
        prefix, key, rest = m.groups()
        if prices and key.lower() in PRICES:
            rest = PRICE.sub(f"${PRICES[key.lower()]}", rest, count=1)
        wanted = bool(KEYS.match(key))
        out.append(prefix + (add_names(rest) if wanted else rest))
        if not rest.rstrip("\r\n").endswith('"'):
            key_open = wanted
    return "".join(out)


def write_all(outputs: list[tuple[Path, bytes]]) -> None:
    """Write each file to <name>.new, then rename all. Write nothing when a step fails."""
    temps = [path.with_name(path.name + ".new") for path, _ in outputs]
    try:
        for (path, data), temp in zip(outputs, temps, strict=True):
            path.parent.mkdir(parents=True, exist_ok=True)
            temp.write_bytes(data)
        for (path, _), temp in zip(outputs, temps, strict=True):
            os.replace(temp, path)
    finally:
        for temp in temps:
            temp.unlink(missing_ok=True)


def main() -> int:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if len(args) != 1:
        print("usage: gen_weapon_names.py HALF_LIFE_DIR [--no-prices]", file=sys.stderr)
        return 2
    root = Path(args[0])
    prices = "--no-prices" not in sys.argv
    loc_in = root / "czero/resource/czero_english.txt"
    loc_out = root / "czero_addon/resource/czero_english.txt"
    titles_in = root / "czero/titles.txt"
    titles_out = root / "czero_addon/titles.txt"

    missing = [p for p in (loc_in, titles_in) if not p.is_file()]
    for path in missing:
        print(f"error: {path} not found", file=sys.stderr)
    if missing:
        return 1

    try:
        loc = loc_in.read_bytes().decode("utf-16")
        titles = titles_in.read_bytes().decode("latin-1")
        outputs = [
            (loc_out, convert_localization(loc, prices).encode("utf-16")),
            (titles_out, add_names(titles).encode("latin-1")),
        ]
        write_all(outputs)
    except (OSError, UnicodeError) as e:
        print(f"error: {e}", file=sys.stderr)
        return 1

    for path, _ in outputs:
        print(f"wrote {path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
