# Credits

czero-modernized stands on the work of many people. This file names each project that the mod uses, each source that we learned from, and each third-party mod that we played with. Thank you to all of them.

## Frameworks (the installer downloads them from the official site)

| Project | Authors | Licence | Link |
|---|---|---|---|
| AMX Mod X 1.10 | AMX Mod X Dev Team (AlliedModders LLC); Pawn compiler by ITB CompuPhase | GPL-3.0-or-later with exceptions | <https://www.amxmodx.org/> |
| Metamod 1.21.1-am | Will Day; AlliedModders build | GPL-2.0-or-later | <https://www.amxmodx.org/release/metamod-1.21.1-am.zip> |

## Third-party code in this repository

| Plugin | Author | Licence | Our change |
|---|---|---|---|
| Respawn from bots (`plugins/scripting/respawn.sma`) | SPiNX ([djearthquake/amxx](https://github.com/djearthquake/amxx), [AlliedModders thread](https://forums.alliedmods.net/showthread.php?t=328822)) | AGPL-3.0-or-later | New cvar `respawn_protect` (seconds with no damage after a bot takeover). The change is marked in the file header. |

## Sources that we learned from

| Source | Used for |
|---|---|
| [akiver/csgo-sharecode](https://github.com/akiver/csgo-sharecode) (MIT) | The layout of the CS2 crosshair share code. Our C code in `client/cs2_share_code.h` follows its documentation. |
| [SwagSoftware/Kisak-Strike](https://github.com/SwagSoftware/Kisak-Strike) | Formulas and values of CS:GO recoil, inaccuracy, flashes and grenades. See "A note on CS:GO game code" in the README. |
| [SteamDB GameTracking-CS2](https://github.com/SteamDatabase/GameTracking-CS2) | The CS2 file `scripts/weapons.vdata`, from which the weapon tables come. |
| [ReGameDLL_CS](https://github.com/rehlds/ReGameDLL_CS) | How the CZ game code computes damage, range, armor and spread. |
| [Valve Developer Community](https://developer.valvesoftware.com/wiki/Counter-Strike:_Global_Offensive/Mapper%27s_Reference) | The CS:GO fall damage formula. |
| [totalcsgo.com command pages](https://totalcsgo.com/commands) | CS2 shield values. |
| CS2 crosshair guides ([crosshair-pro.com](https://crosshair-pro.com/guides/cs2-crosshair-update/), [skinsmonkey.com](https://skinsmonkey.com/blog/cs2-crosshair-update-september-2026/), [cs2news.gg](https://cs2news.gg/cs2-update/cs2-update-2026-09-30-166402)) | The text descriptions of the newer CS2 crosshair styles. |

## Game art in the banner

The banner at the top of the README, which is also the social preview (`site/img/social-preview.jpg`), uses the Counter-Strike: Condition Zero menu art and logo from the game files. The art is by Valve Corporation and Turtle Rock Studios. Counter-Strike and Condition Zero are trademarks of Valve Corporation. The radar (de_nuke) and the crosshair in the banner come from this mod. If Valve asks, we will replace the banner.

## Mods that go well with czero-modernized

These mods are not in this repository, because they are not ours to share. Get them from their authors' pages. We list the changes that we made for our own game, so that you can make them if you want to.

### Plugins

| Plugin | Author | Link | Our local change |
|---|---|---|---|
| CS:GO Inspect Weapon | hellmonja | [GameBanana](https://gamebanana.com/mods/39857) | The plugin uses only the inspect animations that the CS:GO Weapon Pack #4 models have (no knife animation 10, no Deagle animations 8 to 10). |
| CS:GO Assault Scope (AUG and SG552 lens view) | hellmonja; scope models by Schiff | GameBanana | An array for 33 players, a named HUD field, an owner check on reload, no entity writes on disconnect. |
| Kill Assist | Digi (Hunter-Digital) | [AlliedModders](https://forums.alliedmods.net/showthread.php?t=91360) | A cvar for the assist money as a part of the real kill award (for CS2 Kill Rewards), and hooks for the CZ bot class. |
| Weapon Use Pickup | fl0wer and Schwarper | not found | We ported it from ReAPI to fakemeta for the stock CZ server. We do not share the port, because we did not find its licence. |
| C4 Timer | cheap_suit | [GameBanana](https://gamebanana.com/mods/39854) | none |
| Hitmarker + Damage | Rex | [GameBanana](https://gamebanana.com/mods/730474) | none |
| CS:GO Headshot Kill Sound | aKuay | [GameBanana](https://gamebanana.com/mods/727013) | none |

### Models, campaigns and maps

| Mod | Author | Link |
|---|---|---|
| CS:GO Weapon Pack (Update #4): view, world and player-held models with inspect animations | see the GameBanana page | [GameBanana](https://gamebanana.com/mods/227148) |
| Unification Playermodel Pack | see the GameBanana page | [GameBanana](https://gamebanana.com/mods/450744) |
| Official Maps Tour mission pack (OMT CT and OMT T) | Irv\|n3 | [GameBanana](https://gamebanana.com/mods/35072) |
| Unfinished Business cut-maps mission pack | Smolbreyn | [GameBanana](https://gamebanana.com/mods/658236) |
| de_survivor_cz (remaster) | original map by Michael "3D_Mike" Visser, CZ version by Rotary_chicken | [GameBanana](https://gamebanana.com/mods/646223) |
| de_drought_cz | Ozzymonger | [GameBanana](https://gamebanana.com/mods/57800) |
| de_hankagai_cz (2018 remake) | ESCalation; original map by Erik Doescher (Gearbox Software) | [GameBanana](https://gamebanana.com/mods/57838) |
| cs_thinice | Asertywny | [GameBanana](https://gamebanana.com/mods/57718) |

The Reload Animation Sync plugin (off by default) has timers for the CS:GO Weapon Pack Update #4 models. With other models, run `tools/gen_reload_animation_data.py` first.

## Valve

Counter-Strike, Condition Zero, CS:GO and CS2 are made by Valve Corporation. This project is not affiliated with or endorsed by Valve. The repository has no Valve game files. The installer changes copies of the game's own text and menu files on your computer.
