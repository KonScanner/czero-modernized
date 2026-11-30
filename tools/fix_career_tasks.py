"""Make CZ career tasks possible for the side of each campaign.

Usage: python3 -I fix_career_tasks.py CZERO_DIR [--apply]

Without --apply, the script only prints the changes.

Changes:
- A weapon task (killwith, headshotwith, injurewith) with a gun that only the
  other team can buy gets a gun of the same kind that the player's team can buy.
  If the task list of the map already uses that gun, the next choice is used.
- A task with the count and the weapon in the wrong order is put right.
- Hard and Expert: MatchWins 6. MatchWinBy is at least 2 in each file.

The side comes from "Team" in the Overview.vdf of a mission pack. The stock
campaign (CareerGame*.vdf) has no Overview.vdf and is a CT campaign.
"""

import os
import re
import shutil
import sys
from pathlib import Path

WEAPON_TASKS = {"killwith", "headshotwith", "injurewith"}

# Gun that only the other team can buy -> choices for this team, best first.
REPLACE = {
    "CT": {
        "ak47": ["m4a1", "famas", "aug", "rifle"],
        "galil": ["famas", "m4a1", "rifle"],
        "sg552": ["aug", "m4a1", "rifle"],
        "g3sg1": ["sg550", "sniper"],
        "mac10": ["tmp", "smg"],
        "elites": ["fn57", "pistol"],
    },
    "T": {
        "m4a1": ["ak47", "galil", "sg552", "rifle"],
        "famas": ["galil", "ak47", "rifle"],
        "aug": ["sg552", "ak47", "rifle"],
        "sg550": ["g3sg1", "sniper"],
        "tmp": ["mac10", "smg"],
        "fn57": ["elites", "pistol"],
        "shield": ["pistol", "deagle"],
    },
}
HARD_LEVELS = ("Hard.vdf", "Expert.vdf", "CareerGameHard.vdf", "CareerGameExpert.vdf")
MATCH_WINS = 6
MIN_WIN_BY = 2


def side_of(path: Path) -> str:
    overview = path.parent / "Overview.vdf"
    if path.name.startswith("CareerGame") or not overview.exists():
        return "CT"
    found = re.search(r'"Team"\s+"(\w+)"', overview.read_text(errors="replace"))
    return found.group(1).upper() if found else "CT"


def fix_task(task: str, used: set[tuple[str, str]], table: dict[str, list[str]]) -> str:
    parts = task.split()
    if len(parts) < 3 or parts[0] not in WEAPON_TASKS:
        return task
    if not parts[1].isdigit() and parts[2].isdigit():
        parts[1], parts[2] = parts[2], parts[1]
    weapon = parts[2].lower()
    if weapon in table:
        for choice in table[weapon]:
            if (parts[0], choice) not in used:
                parts[2] = choice
                break
        else:
            parts[2] = table[weapon][-1]
    used.add((parts[0], parts[2].lower()))
    return " ".join(parts)


def fix_tasks_value(value: str, table: dict[str, list[str]]) -> str:
    tasks = re.findall(r"'([^']*)'", value)
    used = {(t.split()[0], t.split()[2].lower()) for t in tasks if len(t.split()) > 2}
    new = []
    for task in tasks:
        parts = task.split()
        if len(parts) > 2:
            used.discard((parts[0], parts[2].lower()))
        new.append(fix_task(task, used, table))
    return " ".join(f"'{task}'" for task in new)


def fix_file(path: Path) -> tuple[str, list[str]]:
    """The new text (latin-1 decoded, so each byte and each line end stays) and the notes."""
    text = path.read_bytes().decode("latin-1")
    table = REPLACE[side_of(path)]
    notes: list[str] = []

    def map_name(position: int) -> str:
        names = re.findall(r'^\s*"([\w]+)"\s*$', text[:position], flags=re.MULTILINE)
        return names[-1] if names else "?"

    def on_tasks(match: re.Match[str]) -> str:
        old = match.group(2)
        new = fix_tasks_value(old, table)
        if new != old:
            notes.append(f"  {map_name(match.start())}: {old}  ->  {new}")
        return f"{match.group(1)}{new}{match.group(3)}"

    text = re.sub(r'("tasks"\s+")([^"]*)(")', on_tasks, text)

    if path.name in HARD_LEVELS:
        before = text
        text = re.sub(r'("MatchWins"\s+")\d+(")', rf"\g<1>{MATCH_WINS}\g<2>", text)
        if text != before:
            notes.append(f"  MatchWins -> {MATCH_WINS}")

    def on_win_by(match: re.Match[str]) -> str:
        if int(match.group(2)) >= MIN_WIN_BY:
            return match.group(0)
        notes.append(f"  MatchWinBy {match.group(2)} -> {MIN_WIN_BY}")
        return f"{match.group(1)}{MIN_WIN_BY}{match.group(3)}"

    text = re.sub(r'("MatchWinBy"\s+")(\d+)(")', on_win_by, text)
    return text, notes


def write_file(path: Path, text: str) -> None:
    """Keep the first backup (<file>.bak), then replace the file through a temp file."""
    backup = path.with_name(path.name + ".bak")
    if not backup.exists():
        backup.write_bytes(path.read_bytes())
    temp = path.with_name(path.name + ".new")
    try:
        temp.write_bytes(text.encode("latin-1"))
        shutil.copymode(path, temp)
        os.replace(temp, path)
    finally:
        temp.unlink(missing_ok=True)


def main() -> int:
    if len(sys.argv) < 2 or sys.argv[1].startswith("--"):
        print("usage: fix_career_tasks.py CZERO_DIR [--apply]", file=sys.stderr)
        return 2
    root = Path(sys.argv[1])
    apply = "--apply" in sys.argv[2:]
    files = sorted(root.glob("CareerGame*.vdf")) + sorted(
        root.glob("MissionPacks/*/*.vdf")
    )
    for path in files:
        if path.name == "Overview.vdf":
            continue
        new, notes = fix_file(path)
        if not notes:
            continue
        print(f"{path.relative_to(root)} ({side_of(path)})")
        print("\n".join(notes))
        if apply:
            write_file(path, new)
    return 0


if __name__ == "__main__":
    sys.exit(main())
