# Changelog

## Unreleased

- CS2 Radar 1.2: a map change clears the hostages of the last map. Before, a bomb map after a hostage map showed the old hostages, for example de_torn_cz after cs_havana_cz.
- Bot Clear Shot (new plugin): team mate bots do not fire through you. When you are in the line of fire, a bot holds its fire, steps to the side away from you, and fires again when the line is clear. The stock check uses one thin line and works only with friendly fire on.
- CS:GO Flash 1.1: the flash screen follows CS:GO. The screen lasts fade / 1.4 with no extra hold, stays fully white until 3 s are left, and then fades on the CS:GO curve. A full flash lasts at most 5.4 s, not 11.25 s. Death and spawn clear the screen. New cvar `csgo_flash_screen_time` (1.0 = CS:GO).

## 1.0.0

The first public release.

- 29 AMX Mod X plugins: CS2 weapons, tracers, silencers, CS:GO grenades and flashes, the CS2 economy, prices, kill awards and reserve ammo, the round damage report, CS:GO movement and fall damage, bot behaviour (team flashes, defuse kits, bot takeover), and fixes (spawn deaths, career restart, weapon drops, stuck hostages).
- Linux client add-on: the CS2 radar (radar files for all 47 official maps, levels for maps with floors above each other), the CS2 crosshair with the builder and share codes, the CS2 view model position and screen kick, the career menu fix.
- Bot Ear (Linux Metamod plugin): bots do not hear sounds through walls.
- Installers for Linux (`install.sh`) and Windows (`install.ps1`, `install.bat`), with a manifest, backups and an uninstall.
- Tools: the radar generator (also for maps with no nav mesh), the weapon data generators, the gun name text.

Install: download the archive for your system below, extract it, and run the installer. See the [README](https://github.com/KonScanner/czero-modernized#install).
