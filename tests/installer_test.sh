#!/usr/bin/env bash
# Installer test (Linux): a fake game folder with small synthetic stock files.
# It runs install.sh, a second install, and --uninstall, and checks the result.
# The first install downloads Metamod and AMX Mod X from amxmodx.org.
# Usage: tests/installer_test.sh   (after scripts/build.py)
# The check strings are in single quotes on purpose: check() runs them later with eval.
# shellcheck disable=SC2016
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
G=$W/Half-Life
fails=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fails=$((fails + 1)); fi; }

mkdir -p "$G/czero/cl_dlls" "$G/czero/resource" "$G/cstrike/resource/UI"
printf 'game "Condition Zero"\ngamedll_linux "dlls/cs.so"\nfallback_dir "cstrike"\n' > "$G/czero/liblist.gam"
echo stub > "$G/czero/cl_dlls/client.so"
printf '// my settings\nfps_max 144\n' > "$G/czero/userconfig.cfg"
printf 'VERSION 1.0\n\nDESCRIPTION INFO_OPTIONS\n{\n\t"cl_test"\n\t{\n\t\t"Test"\n\t\t{ BOOL }\n\t\t{ "0" }\n\t}\n}\n' > "$G/czero/user.scr"
printf '"GameMenu"\n{\n\t"5"\n\t{\n\t\t"label" "Players"\n\t}\n\t"6"\n\t{\n\t\t"label" ""\n\t}\n}\n' > "$G/czero/resource/GameMenu.res"
for f in BuyEquipment_CT BuyEquipment_TER BuyPistols_CT BuyPistols_TER BuyRifles_CT BuyRifles_TER; do
	printf '"x"\n{\n\t"A"\n\t{\n\t\t"command"\t\t"ak47"\n\t\t"cost"\t\t\t"2500"\n\t}\n\t"B"\n\t{\n\t\t"command"\t\t"glock"\n\t\t"cost"\t\t\t"400"\n\t}\n\t"C"\n\t{\n\t\t"command"\t\t"vest"\n\t\t"cost"\t\t\t"650"\n\t}\n}\n' > "$G/cstrike/resource/UI/$f.res"
done
printf '"lang"\r\n{\r\n"Tokens"\r\n{\r\n"Cstrike_AK47"\t"CV-47"\r\n"CStrike_AK47Price"\t": $2500"\r\n}\r\n}\r\n' | iconv -f UTF-8 -t UTF-16 > "$G/czero/resource/czero_english.txt"
printf 'AK_TITLE\n{\nCV-47\n}\n' > "$G/czero/titles.txt"
snapshot() { (cd "$W" && find Half-Life -type f -not -path '*/addons/amxmodx/*' -not -path '*/addons/metamod/*' | sort | xargs sha256sum); }
snapshot > "$W/before.txt"

"$ROOT/install.sh" --game "$G" --yes > "$W/install.log" 2>&1 || { cat "$W/install.log"; exit 1; }
A=$G/czero/addons/amxmodx
check "AMX Mod X downloaded" '[ -f "$A/dlls/amxmodx_mm_i386.so" ]'
check "Metamod downloaded" '[ -f "$G/czero/addons/metamod/dlls/metamod.so" ]'
check "plugins copied" '[ "$(ls "$A"/plugins/cs2_*.amxx | wc -l)" -ge 5 ]'
check "plugin list" '[ -f "$A/configs/plugins-czero-modernized.ini" ]'
check "amxx.cfg runs our config" 'grep -qx "exec addons/amxmodx/configs/czero-modernized.cfg" "$A/configs/amxx.cfg"'
check "Metamod loads AMX Mod X" 'grep -q "amxmodx_mm_i386.so" "$G/czero/addons/metamod/plugins.ini"'
check "Metamod loads Bot Ear" 'grep -q "bot_ear_mm_i386.so" "$G/czero/addons/metamod/plugins.ini"'
check "client add-on" '[ -f "$G/czero_addon/cl_dlls/client.so" ]'
check "radar files" '[ "$(ls "$G"/czero/addons/cs2_crosshair/radar/*.rad | wc -l)" -ge 40 ]'
check "user.scr entries before the last brace" '[ "$(tail -1 "$G/czero_addon/user.scr")" = "}" ] && grep -q xhair_enabled "$G/czero_addon/user.scr"'
check "Esc menu item before item 6" 'awk "/xhair_builder/ {b = NR} /\"6\"/ {s = NR} END {exit !(b && s && b < s)}" "$G/czero_addon/resource/GameMenu.res"'
check "buy menu: AK-47 cost 2700" 'grep -A1 "\"ak47\"" "$G/czero_addon/resource/UI/BuyRifles_TER.res" | grep -q "\"2700\""'
check "buy menu: glock cost 200" 'grep -A1 "\"glock\"" "$G/czero_addon/resource/UI/BuyPistols_CT.res" | grep -q "\"200\""'
check "buy menu: a button with no price change stays" 'grep -A1 "\"ak47\"" "$G/czero_addon/resource/UI/BuyPistols_CT.res" | grep -q "\"2500\""'
check "gun names and price labels" 'iconv -f UTF-16 -t UTF-8 "$G/czero_addon/resource/czero_english.txt" | grep -q "CV-47 (AK-47)" && iconv -f UTF-16 -t UTF-8 "$G/czero_addon/resource/czero_english.txt" | grep -q "\$2700"'
check "userconfig.cfg runs the client config, user lines stay" 'grep -qx "exec czero-modernized-client.cfg" "$G/czero/userconfig.cfg" && grep -qx "fps_max 144" "$G/czero/userconfig.cfg"'

"$ROOT/install.sh" --game "$G" --yes > "$W/install2.log" 2>&1
check "second install: one block only" '[ "$(grep -c "exec czero-modernized-client.cfg" "$G/czero/userconfig.cfg")" = 1 ]'

echo "csgo_grenades.amxx debug" >> "$A/configs/plugins.ini"
cp "$A/configs/plugins.ini" "$W/plugins.ini"
"$ROOT/install.sh" --game "$G" --yes > "$W/install3.log" 2>&1
check "old plugin line turned off" 'grep -q "^;czero-modernized-off;csgo_grenades.amxx debug" "$A/configs/plugins.ini"'

"$ROOT/install.sh" --game "$G" --uninstall > "$W/uninstall.log" 2>&1
check "uninstall: plugins.ini restored" 'cmp -s "$A/configs/plugins.ini" "$W/plugins.ini"'
check "uninstall: game files as before" 'snapshot | cmp -s - "$W/before.txt"'
check "uninstall: AMX Mod X stays loaded" 'grep -q "amxmodx_mm_i386.so" "$G/czero/addons/metamod/plugins.ini"'
check "uninstall: Bot Ear line removed" '! grep -q "bot_ear" "$G/czero/addons/metamod/plugins.ini"'

# A Python that fails must not leave an empty text file (the game would show no text).
mkdir -p "$W/bin"
printf '#!/bin/sh\nexit 1\n' > "$W/bin/python3"
chmod +x "$W/bin/python3"
PATH="$W/bin:$PATH" "$ROOT/install.sh" --game "$G" --yes > "$W/install4.log" 2>&1
check "failed gun name tool: no text file in czero_addon" '[ ! -e "$G/czero_addon/resource/czero_english.txt" ] && [ ! -e "$G/czero_addon/titles.txt" ]'
check "failed gun name tool: the installer says so" 'grep -q "gun name tool failed" "$W/install4.log"'
"$ROOT/install.sh" --game "$G" --uninstall > /dev/null 2>&1

echo
if [ $fails = 0 ]; then echo "TEST PASSED"; else echo "TEST FAILED ($fails)"; exit 1; fi
