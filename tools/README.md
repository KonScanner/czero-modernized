# Tools

Python 3.11+ tools. Run each one with `python3 -I <tool> ...`. `gen_radar.py` also needs NumPy.

| Tool | What it does |
|---|---|
| `gen_radar.py` | Makes the CS2 radar files (`<map>.rad`) from the BSP and the bot nav mesh. A map with no nav mesh gets a walk mesh. `--preview DIR` also writes a PNG for each level. `--icons radar_icons.png` writes `icons.rad`. |
| `radar_icons.svg`, `radar_icons.png` | The radar icon atlas (16 cells of 128 px). |
| `gen_weapon_names.py` | Writes copies of the CZ text files to `czero_addon` with the CS2 gun name after each CZ name ("CV-47 (AK-47)") and the CS2 price labels. The installers run it. |
| `gen_cs2_weapon_data.py` | `weapons.vdata` to `plugins/scripting/cs2_weapon_data.inc` (CS2 Weapons). |
| `gen_cs2_rules_data.py` | `weapons.vdata` to `plugins/scripting/cs2_rules_data.inc` (kill awards, hit slowdown). |
| `gen_crosshair_data.py` | `weapons.vdata` to `client/cs2_crosshair_data.h` (crosshair inaccuracy and screen kick). |
| `cs2_recoil.py` | The CS2 recoil pattern generator and a spray simulator (PNG plots). See the note on CS:GO code in the main README. |
| `gen_reload_animation_data.py` | Reads the view models and writes `reload_animation_data.inc` (Reload Animation Sync). |
| `compare_weapons.py` | A CZ against CS2 table of weapon values. Needs the ReGameDLL_CS source files. |
| `cz_vs_cs2_weapons.md` | The table that `compare_weapons.py` wrote. |
| `fix_career_tasks.py` | Makes the career weapon tasks use guns of the player's side. Without `--apply` it only prints the changes. `--apply` changes the files in place, so make a backup first. |
| `vpk_extract.py` | Extracts files from a Source 2 VPK archive. |
| `cz_hang_watch.py` | Linux: makes a core dump when the game hangs, for bug reports. |

## The CS2 weapon data

The repository does not include the Valve file `scripts/weapons.vdata`. Get it from [SteamDB GameTracking-CS2](https://github.com/SteamDatabase/GameTracking-CS2) (`game/csgo/pak01_dir/scripts/weapons.vdata`), or extract it from your CS2 install with `vpk_extract.py`. Then:

```sh
python3 -I tools/gen_cs2_weapon_data.py weapons.vdata plugins/scripting/cs2_weapon_data.inc
python3 -I tools/gen_cs2_rules_data.py weapons.vdata plugins/scripting/cs2_rules_data.inc
python3 -I tools/gen_crosshair_data.py weapons.vdata client/cs2_crosshair_data.h
```

Then build again (`scripts/build.py`).
