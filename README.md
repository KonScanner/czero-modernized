<div align="center">

![czero-modernized: the Condition Zero art in its 2004 colours and in a CS2 grade, with the CS2 radar and crosshair](site/img/social-preview.jpg)

# czero-modernized

### Play Counter-Strike: Condition Zero with the feel of CS2.

The CS2 radar, the CS2 crosshair, CS2 recoil and damage, CS:GO grenades, the CS2 economy and smarter bots.<br>
The classic maps, bots and career mode stay. Everything runs on your own machine.

[![CI](https://github.com/KonScanner/czero-modernized/actions/workflows/ci.yml/badge.svg)](https://github.com/KonScanner/czero-modernized/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/KonScanner/czero-modernized?label=release&color=f0a020)](https://github.com/KonScanner/czero-modernized/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/KonScanner/czero-modernized/total?color=f0a020)](https://github.com/KonScanner/czero-modernized/releases)
[![Licence: GPL-3.0](https://img.shields.io/badge/licence-GPL--3.0-blue)](LICENSE)
![Platforms: Linux and Windows](https://img.shields.io/badge/platforms-Linux%20%7C%20Windows-informational)

**[Download](https://github.com/KonScanner/czero-modernized/releases/latest)** ·
**[Web site](https://konscanner.github.io/czero-modernized/)** ·
**[Features](#features)** ·
**[Install](#install)** ·
**[FAQ](#faq)**

</div>

## Why

Condition Zero has the best offline bots of the classic Counter-Strike games. But after CS:GO and CS2, the old game feels slow and hard to read. The radar is a small green box. The crosshair has one style. The guns kill in a different number of hits. The grenades fly differently. And the bots hear you through walls.

**czero-modernized** brings the rules and the HUD of CS2 into CZ. Each change is a separate plugin with its own on/off setting, so you keep only what you like. The installer keeps a list of each change, and one command removes all of them.

## At a glance

| | Stock Condition Zero | With czero-modernized |
|---|---|---|
| **Radar** | A small green box with dots | The CS2 radar: a real map picture, bomb site letters, levels, rotation, and the full map on TAB |
| **Crosshair** | One style, one size | All CS2 styles, an in-game builder (F4), and real CS2 share codes |
| **Guns** | CS 1.6 numbers | CS2 damage, armor penetration, range, recoil pattern and inaccuracy for all 24 guns |
| **Grenades** | One throw | CS:GO throws (full, medium, underhand), CS:GO flight, CS:GO flashes |
| **Money** | The CS 1.6 economy | CS2 prices, kill awards, the loss ladder, free reserve ammo, round MVP |
| **Movement** | CS 1.6 | CS:GO acceleration, stop speed and air control, CS2 fall damage, CS2 tagging |
| **Bots** | Hear you through walls, fire through you | Hear a sound only along a walkable path, step aside to get a clear shot past you, throw team flashes away from your eyes, buy defuse kits |
| **When you die** | You watch | Press E to take over the team mate bot that you watch, as in CS:GO |

## See it in action

![de_dust2 with the CS2 radar, the CS2 crosshair and the CS2 view model position](site/img/hero.jpg)

| | |
|---|---|
| ![CS2 radar on de_dust2: rotating view and the full map on TAB](site/img/radar-dust2.png) | ![CS2 radar on de_nuke: the upper level and the lower level](site/img/radar-nuke-levels.png) |
| **CS2 radar on de_dust2.** Left: the rotating view. Right: hold TAB for the full map. | **Levels on de_nuke.** The radar shows your level bright and the other level dim. |
| ![The crosshair builder panel](site/img/crosshair-builder.jpg) | ![Round end: kill awards, round MVP and the damage report](site/img/round-end.jpg) |
| **Crosshair builder (F4).** It reads and writes real CS2 share codes. | **Round end.** CS2 kill awards, the round MVP and the damage report. |

![Radar pictures of 12 maps](site/img/radar-gallery.png)

A tool reads the map geometry and the bot nav mesh, and draws the radar picture. The release has radar files for all 47 official CS and CZ maps. The tool can also draw a radar for a custom map, even a map with no nav mesh ([how](#radar-files-for-other-maps)).

## Quick start

1. Download the archive for your system from the **[latest release](https://github.com/KonScanner/czero-modernized/releases/latest)**.
2. Close the game. Extract the archive, then run `./install.sh` (Linux) or double-click `install.bat` (Windows).
3. In Steam, add the launch options that the installer shows. Then start the game and play against bots.

The details are in [Install](#install).

## Features

Highlights:

- 🗺️ **CS2 Radar**: a map picture for each map, bomb site letters, levels for maps with floors above each other, team mate spots.
- 🎯 **CS2 Crosshair**: CS2 styles, an in-game builder, and CS2 share codes that you can copy from CS2 and paste into CZ.
- 🔫 **CS2 Weapons**: CS2 damage, recoil and inaccuracy, CS2 tracers, the CS2 screen kick and view model position.
- 💣 **CS:GO Grenades and Flash**: three throw strengths, CS:GO flight, smoke that pops when it stops, CS:GO flash rules.
- 💰 **CS2 Economy**: CS2 prices, kill awards, round money, reserve ammo, round MVP and the damage report.
- 🏃 **CS:GO Movement**: CS:GO acceleration and air control, CS2 fall damage, CS2 tagging.
- 🤖 **Smarter bots**: no hearing through walls, no shots through you, team flashes away from your eyes, defuse kits, bot takeover with E.
- 🔧 **Fixes**: no deaths at round start, no stuck career menu, no stuck hostages, career restart keeps your score.

<details>
<summary><b>All features</b>, with platforms and defaults (click to open)</summary>

<!-- features:start -->

| Feature | What it does | Platforms | Default |
|---|---|---|---|
| **CS2 Radar** | A CS2-style radar in the top left corner, made ahead of time for 47 official maps, with levels for maps that have floors above each other. | Linux | on |
| **CS2 Crosshair** | The CS2 crosshair styles, an in-game crosshair builder (F4) and real CS2 share codes. | Linux | on |
| **Armor HUD** | The armor value flashes when you buy a helmet. | Linux + Windows | on |
| **Round Damage Report** | At round end: the CS2 damage report in the console, and a short list on the HUD. | Linux + Windows | on |
| **C4 Beep** | The planted bomb beeps faster as the time goes down, from 1 s to 0.15 s, as in CS2. | Linux + Windows | on |
| **Radar Spot** | Enemies that a team mate can see show as red dots on your radar, as in CS2. | Linux | on |
| **Defuse Animation** | Other players see the defuser kneel and work on the bomb, as in CS2. | Linux + Windows | on |
| **CS2 View** | CS2 view model position, the CS2 screen kick of each shot, and a view that follows the server recoil. | Linux | on |
| **CS:GO Grenades** | CS:GO throws: left click = full, right click = underhand, both = medium; CS:GO flight; smoke pops when it stops. | Linux + Windows | on |
| **Silencer Default** | The M4A1 and the USP always have the silencer on, as the M4A1-S and USP-S in CS2. Bots too. | Linux + Windows | on |
| **CS2 Weapons** | CS2 damage, armor penetration, range, head shot multiplier, speed, recoil pattern and inaccuracy for all 24 guns. | Linux + Windows | on |
| **CS:GO Shield** | A raised shield also stops shots on the legs, and takes less explosion damage, as in CS2. | Linux + Windows | on |
| **Reload Animation Sync** | Reload timers that match the animations of the CS:GO Weapon Pack (Update #4) view models. | Linux + Windows | off |
| **CS2 Tracers** | Tracers on the real path of the bullets, as in CS2, for players and bots. | Linux + Windows | on |
| **CS2 Hit Slowdown** | The speed limit after a hit depends on the gun, as in CS2 (tagging). | Linux + Windows | on |
| **Silent Reload** | Hold R during a reload for a slow, silent reload, as in CS2. | Linux | on |
| **CS2 Kill Rewards** | The CS2 kill award of each gun: AWP $100, SMG $600, M3 $900, knife $1500. | Linux + Windows | on |
| **Autobuy Keep** | F1 autobuy and F2 rebuy do not replace a main gun or a shield that you already have. | Linux + Windows | on |
| **CS2 Reserve Ammo** | Free, full reserve ammo at each spawn and with each new gun, as in CS2. Ammo buy commands are off. | Linux + Windows | on |
| **CS2 Prices** | CS2 prices: vest $600, AK-47 $2700, M4A1 $2900, Glock and USP $200, P228 and Elites $300, Five-seveN $500, Deagle $700. | Linux + Windows | on |
| **CS2 Economy** | CS2 round money: win and loss ladder, plant and defuse bonus, team money list, round MVP. | Linux + Windows | on |
| **CS:GO Movement** | CS:GO acceleration, stop speed and air control, and a lighter jump penalty. | Linux + Windows | on |
| **CS2 Fall Damage** | The CS:GO/CS2 fall damage rule: short drops are free, long drops hurt more. | Linux + Windows | on |
| **Bot Ear** | Bots no longer hear sounds through walls. A sound must reach them along a walkable path. | Linux | on |
| **Respawn from Bots (bot takeover)** (changed third-party) | When you are dead, press E to take over the team mate bot that you watch, as in CS:GO. | Linux + Windows | on |
| **CS:GO Flash** | CS:GO flash rules: bots get flashed as players do in CS:GO, and you get the CS:GO screen effect. | Linux + Windows | on |
| **Bot Kits** | CT bots on Hard and Expert buy a defuse kit when they keep enough money for the next round. | Linux + Windows | on |
| **Bot Team Flash** | Team mate bots aim their flashes so that the flash pops out of your sight and in front of the enemies. | Linux + Windows | on |
| **Bot Clear Shot** | Team mate bots do not fire through you. A bot steps to the side, away from you, and fires again when the line is clear. | Linux + Windows | on |
| **Career Menu Fix** | ESC and Enter no longer close the career round end menu, so the career match does not get stuck. | Linux | on |
| **Hostage Assist** | Hostages that get stuck or fall behind move to a free spot near their leader. H moves the nearest hostage to you. | Linux + Windows | on |
| **Spawn Guard** | No deaths at round start when a team has more players than free spawn points; players that missed the spawn come back. | Linux + Windows | on |
| **Campaign Restart** | In a career match, sv_restart restarts the round but keeps the tasks, the score and the money. | Linux + Windows | on |
| **Weapon Drop Bounce** | Dropped guns bounce off walls and stop on the floor; a dead player drops the main gun and the pistol. | Linux + Windows | on |
| **Bot Sight Log (diagnostic)** | Writes one log line each time a bot fires at a human, with a real line-of-sight trace. For bug reports only. | Linux + Windows | off |

<!-- features:end -->

"Linux" only: the feature needs the Linux client add-on or a Linux Metamod plugin. All AMX Mod X plugins work on Linux and on Windows.

</details>

## Install

You need Counter-Strike: Condition Zero from Steam.

### Linux

1. Download `czero-modernized-<version>-linux.tar.gz` from the [latest release](https://github.com/KonScanner/czero-modernized/releases/latest).
2. Close the game. Extract the archive, then run the installer:

   ```sh
   tar -xzf czero-modernized-*-linux.tar.gz
   cd czero-modernized-*-linux
   ./install.sh
   ```

3. In Steam, open Condition Zero > Properties > Launch Options, and add:

   ```
   -dll addons/metamod/dlls/metamod.so -addons -insecure
   ```

The installer finds the game in your Steam libraries (also Flatpak and Snap Steam). If Metamod or AMX Mod X is not installed, it downloads the official builds from amxmodx.org and checks their SHA-256. Options: `--game DIR`, `--no-client`, `--no-bot-ear`, `--no-text`, `--no-binds`, `--uninstall`. Run `./install.sh --help` for the list.

### Windows

1. Download `czero-modernized-<version>-windows.zip` from the [latest release](https://github.com/KonScanner/czero-modernized/releases/latest).
2. Close the game. Extract the zip, then double-click `install.bat` (or run `install.ps1` in PowerShell).
3. In Steam, open Condition Zero > Properties > Launch Options, and add:

   ```
   -dll addons\metamod\dlls\metamod.dll -addons -insecure
   ```

> [!NOTE]
> On Windows you get all AMX Mod X plugins. The CS2 radar, the CS2 crosshair, the CS2 view and Bot Ear need the Linux client add-on or a Linux Metamod plugin, so they are not in the Windows install.

### Launch options

| Option | Why |
|---|---|
| `-dll addons/metamod/dlls/metamod.so` (Linux) or `-dll addons\metamod\dlls\metamod.dll` (Windows) | Loads Metamod. AMX Mod X and Bot Ear run in Metamod. |
| `-addons` | Loads the `czero_addon` folder: the Linux client add-on and the menu text (gun names, buy menu prices). In the game, Options > Video > "Allow custom addon content" does the same. |
| `-insecure` | Turns VAC off for your own server. |

> [!WARNING]
> **Online play:** remove these launch options before you join a VAC-secured server. The Linux client add-on changes the game client, and VAC can see changed game files. This mod is for offline games with bots and for LAN games.

### Uninstall

Run `./install.sh --uninstall` (Linux) or `install.ps1 -Uninstall` (Windows). The installer keeps a manifest of each change in `czero/addons/czero-modernized/`. It deletes the files that it added, gives back the files that it replaced, and removes its lines from `amxx.cfg`, `userconfig.cfg` and the Metamod `plugins.ini`. AMX Mod X and Metamod stay, because other plugins can use them. Then remove the launch options.

## Settings

- **Server settings** (all plugins): `czero/addons/amxmodx/configs/czero-modernized.cfg`. Each block has a short comment. Set a value to 0 to turn a feature off.
- **Plugin list**: `czero/addons/amxmodx/configs/plugins-czero-modernized.ini`. Put a `;` before a line to stop that plugin. AMX Mod X loads this file after `plugins.ini`.
- **Client settings and keys**: `czero/czero-modernized-client.cfg` (`userconfig.cfg` runs it).
- **Crosshair** (Linux): `czero/addons/cs2_crosshair/crosshair.cfg`, or the builder (F4).
- **Radar** (Linux): the CS2 cvar names, for example `cl_radar_scale 0.3`, `cl_radar_rotate 1`, `cl_radar_always_centered 0`, `cl_hud_radar_scale 1`. `cs2_radar 0` gives back the stock radar.

| Key | Action |
|---|---|
| E | Use. When you are dead: take over the team mate bot that you watch. |
| H | Move the nearest hostage to you (for a stuck hostage). |
| F1 / F2 | Autobuy / rebuy. They do not replace a main gun that you already have. |
| F3 (Linux) | CS2 crosshair on or off. |
| F4 (Linux) | Crosshair builder. |

Use `--no-binds` to keep your own keys.

## FAQ

<details>
<summary><b>Can I play online with this?</b></summary>

No. The mod is for offline games with bots and for LAN games. Remove the launch options before you join a VAC-secured server.

</details>

<details>
<summary><b>Does it change my Steam game files?</b></summary>

As few as possible. The client add-on and the menu text go into the `czero_addon` folder. The plugins go into `czero/addons`. The installer makes a backup of each file that it replaces, and writes each change into a manifest. `--uninstall` uses the manifest to put everything back.

</details>

<details>
<summary><b>What do I get on Windows?</b></summary>

All AMX Mod X plugins: CS2 weapons, grenades, flashes, economy, movement, bot behaviour, bot takeover and the fixes. The CS2 radar, the CS2 crosshair, the CS2 view and Bot Ear are Linux only, because they need the Linux client add-on or a Linux Metamod plugin.

</details>

<details>
<summary><b>Does career mode still work?</b></summary>

Yes. Two features are for career mode. With Career Menu Fix (Linux), ESC and Enter no longer close the round end menu. Campaign Restart keeps your tasks, score and money after `sv_restart`.

</details>

<details>
<summary><b>Can I keep some features and turn others off?</b></summary>

Yes. Each feature is a separate plugin with its own setting. Set the value to 0 in `czero-modernized.cfg`, or put a `;` before the plugin line in `plugins-czero-modernized.ini`.

</details>

<details>
<summary><b>Does it work with CS 1.6?</b></summary>

We test it only on Condition Zero.

</details>

<details>
<summary><b>Something does not work. What do I send?</b></summary>

Open a [bug report](https://github.com/KonScanner/czero-modernized/issues/new/choose). Give your system, the launch options, the feature, and the steps. Attach the newest file from `czero/addons/amxmodx/logs/`.

</details>

## Build from source

```sh
python3 scripts/build.py --amxx-dir <path>/czero/addons/amxmodx
```

The build checks `mods.toml`, writes `dist/`, compiles the plugins with `amxxpc`, builds the Linux client add-on and Bot Ear with `gcc -m32` (package `gcc-multilib`), updates the feature table in this README, and writes the web site to `_site/`. Use `--no-client` if you have no 32-bit compiler.

| Folder | Content |
|---|---|
| `plugins/scripting/` | AMX Mod X plugin sources (Pawn) and their data tables |
| `client/` | Linux client add-on (C): crosshair, radar, view, career menu fix; `client/radar/` has the radar files |
| `metamod/bot_ear/` | Bot Ear Metamod plugin (C) |
| `tools/` | Python tools: radar generator, weapon data generators, gun name text, career task fix |
| `tests/` | Offline tests: radar render test (all maps), recoil view test, flash fuse test, load harness |
| `game/` | Data for the menu changes that the installer makes |
| `configs/` | Client config template |
| `site/` | The web site template and the pictures |

### Radar files for other maps

```sh
python3 tools/gen_radar.py --game "<Half-Life folder>" de_mymap
```

The tool reads `maps/de_mymap.bsp` and the bot nav mesh `maps/de_mymap.nav`. A map with no nav mesh gets a walk mesh: the tool finds the floors where the player hull of the map fits, and which a player can reach from a spawn point. The output goes to `czero/addons/cs2_crosshair/radar/de_mymap.rad`. The tool needs Python 3.11+ and NumPy.

## Contribute

Bug reports, radar files for custom maps and pull requests are welcome.

- Use the [issue forms](https://github.com/KonScanner/czero-modernized/issues/new/choose) for a bug or an idea.
- Before a pull request, run the build and `tests/run_tests.sh`. The CI runs the same checks.
- Keep each feature in its own plugin with its own on/off setting, and add it to `mods.toml`.

If you like the mod, give the repository a star. It helps other CZ players find it.

## A note on CS:GO game code

Some parts of this mod copy the behaviour of CS:GO. The recoil and inaccuracy model of CS2 Weapons and of the dynamic crosshair, the flash rules of CS:GO Flash, the grenade values of CS:GO Grenades, and `tools/cs2_recoil.py` were made with the help of [Kisak-Strike](https://github.com/SwagSoftware/Kisak-Strike). Kisak-Strike is a public community project that is based on CS:GO source code that leaked in 2020. We wrote our own code for the GoldSrc engine and AMX Mod X, but the formulas and values come from that code. Counter-Strike, CS:GO and CS2 belong to Valve Corporation. If Valve asks, we will remove these parts.

The weapon tables (damage, armor ratio, range, speed, prices, kill awards, recoil size) hold numbers from the CS2 file `scripts/weapons.vdata`. The repository does not include that file. To make the tables again, get the file from [SteamDB GameTracking-CS2](https://github.com/SteamDatabase/GameTracking-CS2) and run the generators in `tools/`.

## Credits

This mod stands on the work of many people. See [CREDITS.md](CREDITS.md) for each person and project that this mod uses or learned from, and for third-party mods that go well with it (CS:GO weapon models, player models, campaign packs, maps). Those mods are not in this repository: get them from their authors' pages.

## Licence

Our code: GNU General Public License v3.0 or later (see [LICENSE](LICENSE)). The Respawn plugin keeps its original licence, AGPL-3.0-or-later.

This project is not affiliated with or endorsed by Valve Corporation. Counter-Strike and Condition Zero are trademarks of Valve Corporation.
