#!/usr/bin/env bash
# czero-modernized installer for Linux.
#
# Usage: ./install.sh [options]
#   --game DIR      the Half-Life folder (default: found in the Steam libraries)
#   --no-client     do not install the Linux client add-on (CS2 radar, crosshair, view)
#   --no-bot-ear    do not install the Bot Ear Metamod plugin
#   --no-text       do not change the menu text (gun names, buy menu prices)
#   --no-binds      do not install the key binds (client config)
#   --uninstall     remove czero-modernized and restore the backed-up files
#   -y, --yes       do not ask questions
#
# The installer writes a manifest of each change to
# czero/addons/czero-modernized/manifest.txt and backs up each file that it
# replaces. A second run first removes the first install.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
VERSION=$(cat "$HERE/VERSION" 2>/dev/null || echo "dev")
MARK_BEGIN="// >>> czero-modernized (do not edit this block)"
MARK_END="// <<< czero-modernized"
INI_BEGIN="; >>> czero-modernized (do not edit this block)"
INI_END="; <<< czero-modernized"
OFF_PREFIX=";czero-modernized-off;"

AMXX_URL=https://www.amxmodx.org/amxxdrop/1.10
AMXX_BASE=amxmodx-1.10.0-git5490-base-linux.tar.gz
AMXX_BASE_SHA=ca8aae6fa1c5fdd9951eb4aaececb4d3f48a72543a15d223176e6a0187079de0
AMXX_CS=amxmodx-1.10.0-git5490-cstrike-linux.tar.gz
AMXX_CS_SHA=22741b6ab71c059d9d674cce49c64a72f588fcd76c3db52e05b133ec28f1414c
METAMOD_URL=https://www.amxmodx.org/release/metamod-1.21.1-am.zip
METAMOD_SHA=1b441c97131f643fd7590bc568a8547ca3d7420ff4534e78a50d04e35fdf4a84

GAME=${CZ_GAME:-}
WITH_CLIENT=1 WITH_BOT_EAR=1 WITH_TEXT=1 WITH_BINDS=1 UNINSTALL=0 YES=0

say() { printf '%s\n' "$*"; }
step() { printf '\n== %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
	case $1 in
		--game) GAME=$2; shift ;;
		--no-client) WITH_CLIENT=0 ;;
		--no-bot-ear) WITH_BOT_EAR=0 ;;
		--no-text) WITH_TEXT=0 ;;
		--no-binds) WITH_BINDS=0 ;;
		--uninstall) UNINSTALL=1 ;;
		-y | --yes) YES=1 ;;
		-h | --help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
		*) die "unknown option: $1 (see --help)" ;;
	esac
	shift
done

# ---------------------------------------------------------------- game folder

steam_libraries() {
	local vdf
	for vdf in "$HOME/.local/share/Steam/steamapps/libraryfolders.vdf" \
		"$HOME/.steam/steam/steamapps/libraryfolders.vdf" \
		"$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/libraryfolders.vdf" \
		"$HOME/snap/steam/common/.local/share/Steam/steamapps/libraryfolders.vdf"; do
		[ -f "$vdf" ] || continue
		dirname "$(dirname "$vdf")"
		sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' "$vdf"
	done
}

find_game() {
	local lib
	while read -r lib; do
		[ -f "$lib/steamapps/common/Half-Life/czero/liblist.gam" ] && { echo "$lib/steamapps/common/Half-Life"; return; }
	done < <(steam_libraries | awk '!seen[$0]++')
}

if [ -z "$GAME" ]; then
	GAME=$(find_game || true)
	[ -n "$GAME" ] || die "Condition Zero not found. Use --game <Half-Life folder>."
fi
GAME=$(cd "$GAME" && pwd)
CZ=$GAME/czero
[ -f "$CZ/liblist.gam" ] || die "$CZ/liblist.gam not found: this is not the Half-Life folder with Condition Zero."
STATE=$CZ/addons/czero-modernized
MANIFEST=$STATE/manifest.txt
say "czero-modernized $VERSION"
say "Game folder: $GAME"

if pgrep -x hl_linux > /dev/null 2>&1; then
	say "NOTE: the game is running. The changes apply at the next game start."
fi

# ---------------------------------------------------------------- manifest helpers

record() { printf '%s\t%s\n' "$1" "$2" >> "$MANIFEST"; }
rel() { printf '%s' "${1#"$GAME"/}"; }

# Copy a file into the game. Back up a file that is there (once).
put() {
	local src=$1 dest=$2 r
	r=$(rel "$dest")
	mkdir -p "$(dirname "$dest")"
	if [ -e "$dest" ]; then
		if ! grep -qxF "backup	$r" "$MANIFEST" && ! grep -qxF "file	$r" "$MANIFEST"; then
			mkdir -p "$(dirname "$STATE/backup/$r")"
			cp -p "$dest" "$STATE/backup/$r"
			record backup "$r"
		fi
	else
		grep -qxF "file	$r" "$MANIFEST" || record file "$r"
	fi
	cp "$src" "$dest.czm-new"
	mv -f "$dest.czm-new" "$dest"
}

# Back up a file once before an edit in place (or record it as new).
before_edit() {
	local f=$1 r
	r=$(rel "$f")
	grep -qxF "backup	$r" "$MANIFEST" && return
	grep -qxF "file	$r" "$MANIFEST" && return
	if [ -e "$f" ]; then
		mkdir -p "$(dirname "$STATE/backup/$r")"
		cp -p "$f" "$STATE/backup/$r"
		record backup "$r"
	else
		mkdir -p "$(dirname "$f")"
		: > "$f"
		record file "$r"
	fi
}

# Add a block of lines at the end of a text file, between markers. The uninstall
# removes only the block, so later edits of the user in the file stay.
add_block() {
	local f=$1 begin=$2 end=$3 body=$4 r
	r=$(rel "$f")
	if [ ! -e "$f" ]; then
		mkdir -p "$(dirname "$f")"
		: > "$f"
		record blockfile "$r"
	fi
	remove_block "$f" "$begin" "$end"
	if [ -s "$f" ] && [ -n "$(tail -c1 "$f")" ]; then printf '\n' >> "$f"; fi
	printf '%s\n%s\n%s\n' "$begin" "$body" "$end" >> "$f"
	grep -qxF "block	$r" "$MANIFEST" || record block "$r"
}

remove_block() {
	local f=$1 begin=$2 end=$3
	[ -f "$f" ] || return 0
	awk -v b="$begin" -v e="$end" '$0 == b {skip = 1; next} $0 == e {skip = 0; next} !skip' "$f" > "$f.czm-new"
	mv -f "$f.czm-new" "$f"
}

# ---------------------------------------------------------------- uninstall

uninstall() {
	[ -f "$MANIFEST" ] || { say "Nothing to remove: no manifest at $MANIFEST"; return 0; }
	step "Removing the earlier install"
	local kind r
	tac "$MANIFEST" | while IFS=$'\t' read -r kind r; do
		case $kind in
			file) rm -f "$GAME/$r" ;;
			backup) [ -f "$STATE/backup/$r" ] && cp -p "$STATE/backup/$r" "$GAME/$r" ;;
			block)
				remove_block "$GAME/$r" "$MARK_BEGIN" "$MARK_END"
				remove_block "$GAME/$r" "$INI_BEGIN" "$INI_END" ;;
			unmark) [ -f "$GAME/$r" ] && sed -i "s/^$OFF_PREFIX//" "$GAME/$r" ;;
			blockfile) [ -f "$GAME/$r" ] && ! grep -q '[^[:space:]]' "$GAME/$r" && rm -f "$GAME/$r" ;;
			*) ;;
		esac
	done
	rm -rf "$STATE"
	say "Removed. AMX Mod X and Metamod stay installed (other plugins can use them)."
}

if [ "$UNINSTALL" = 1 ]; then
	uninstall
	exit 0
fi

DIST=$HERE/dist
[ -d "$DIST/plugins" ] || die "dist/plugins not found. Use a release archive, or run scripts/build.py --amxx-dir <AMX Mod X folder> first."
# Checks before the first change, so that a failure does not leave a part install.
if [ "$WITH_CLIENT" = 1 ]; then
	[ -f "$DIST/linux/client.so" ] || die "dist/linux/client.so not found (or use --no-client)."
	[ -f "$CZ/cl_dlls/client.so" ] || die "czero/cl_dlls/client.so not found: the client add-on loads the game client from there (or use --no-client)."
fi
if [ "$WITH_BOT_EAR" = 1 ]; then
	[ -f "$DIST/linux/bot_ear_mm_i386.so" ] || die "dist/linux/bot_ear_mm_i386.so not found (or use --no-bot-ear)."
fi

if [ "$YES" = 0 ] && [ -t 0 ]; then
	printf '\nInstall czero-modernized into this folder? [y/N] '
	read -r answer
	case $answer in y | Y | yes) ;; *) say "Stopped."; exit 1 ;; esac
fi

uninstall > /dev/null
mkdir -p "$STATE/backup"
: > "$MANIFEST"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# ---------------------------------------------------------------- downloads

fetch() {
	local url=$1 out=$2 sha=$3
	if command -v curl > /dev/null; then curl -fsSL --retry 3 -o "$out" "$url"
	elif command -v wget > /dev/null; then wget -q -O "$out" "$url"
	else die "curl or wget is necessary to download $url"; fi
	echo "$sha  $out" | sha256sum -c --quiet - || die "bad SHA-256 of $url"
}

unzip_one() {
	local zip=$1 member=$2 dest=$3
	if command -v unzip > /dev/null; then unzip -p "$zip" "$member" > "$dest"
	elif command -v python3 > /dev/null; then python3 -I -c 'import sys, zipfile; sys.stdout.buffer.write(zipfile.ZipFile(sys.argv[1]).read(sys.argv[2]))' "$zip" "$member" > "$dest"
	else die "unzip or python3 is necessary to open $zip"; fi
}

step "Metamod"
MM_INI=$CZ/addons/metamod/plugins.ini
if [ -f "$CZ/addons/metamod/dlls/metamod.so" ]; then
	say "Metamod is already installed."
else
	say "Downloading Metamod 1.21.1-am (amxmodx.org)..."
	fetch "$METAMOD_URL" "$TMP/metamod.zip" "$METAMOD_SHA"
	mkdir -p "$CZ/addons/metamod/dlls"
	unzip_one "$TMP/metamod.zip" addons/metamod/dlls/metamod.so "$CZ/addons/metamod/dlls/metamod.so"
	say "Metamod installed in czero/addons/metamod (it stays after an uninstall)."
fi

step "AMX Mod X"
if [ -f "$CZ/addons/amxmodx/dlls/amxmodx_mm_i386.so" ]; then
	say "AMX Mod X is already installed."
else
	say "Downloading AMX Mod X 1.10 (amxmodx.org)..."
	fetch "$AMXX_URL/$AMXX_BASE" "$TMP/base.tar.gz" "$AMXX_BASE_SHA"
	fetch "$AMXX_URL/$AMXX_CS" "$TMP/cs.tar.gz" "$AMXX_CS_SHA"
	tar -xzf "$TMP/base.tar.gz" -C "$CZ"
	tar -xzf "$TMP/cs.tar.gz" -C "$CZ"
	say "AMX Mod X installed in czero/addons/amxmodx (it stays after an uninstall)."
fi
# Metamod loads AMX Mod X. This line stays after an uninstall, as AMX Mod X does.
if ! grep -qs 'amxmodx_mm_i386.so' "$MM_INI"; then
	if [ -s "$MM_INI" ] && [ -n "$(tail -c1 "$MM_INI")" ]; then printf '\n' >> "$MM_INI"; fi
	echo "linux addons/amxmodx/dlls/amxmodx_mm_i386.so" >> "$MM_INI"
fi

step "Plugins"
A=$CZ/addons/amxmodx
for f in "$DIST"/plugins/*.amxx; do put "$f" "$A/plugins/$(basename "$f")"; done
put "$DIST/linux/plugins-czero-modernized.ini" "$A/configs/plugins-czero-modernized.ini"
put "$DIST/linux/czero-modernized.cfg" "$A/configs/czero-modernized.cfg"
add_block "$A/configs/amxx.cfg" "$MARK_BEGIN" "$MARK_END" "exec addons/amxmodx/configs/czero-modernized.cfg"
# A plugin of ours that plugins.ini also loads would run two times: turn the old line off.
if [ -f "$A/configs/plugins.ini" ]; then
	changed=0
	while read -r name; do
		if grep -qE "^[[:space:]]*$name\.amxx([[:space:]]|$)" "$A/configs/plugins.ini"; then
			sed -i -E "s/^([[:space:]]*$name\.amxx([[:space:]]|$))/$OFF_PREFIX\1/" "$A/configs/plugins.ini"
			say "plugins.ini: $name.amxx is now loaded from plugins-czero-modernized.ini"
			changed=1
		fi
	done < <(sed -n 's/^\([a-z0-9_]*\)\.amxx$/\1/p' "$DIST/linux/plugins-czero-modernized.ini")
	[ $changed = 1 ] && record unmark "$(rel "$A/configs/plugins.ini")"
fi
amxx_files=("$DIST"/plugins/*.amxx)
say "${#amxx_files[@]} plugins copied; the list is in addons/amxmodx/configs/plugins-czero-modernized.ini"

if [ "$WITH_BOT_EAR" = 1 ]; then
	step "Bot Ear (Metamod plugin)"
	put "$DIST/linux/bot_ear_mm_i386.so" "$CZ/addons/bot_ear/bot_ear_mm_i386.so"
	add_block "$MM_INI" "$INI_BEGIN" "$INI_END" "linux addons/bot_ear/bot_ear_mm_i386.so"
fi

ADDON=$GAME/czero_addon
if [ "$WITH_CLIENT" = 1 ]; then
	step "Linux client add-on (CS2 radar, crosshair, view)"
	put "$DIST/linux/client.so" "$ADDON/cl_dlls/client.so"
	for f in "$HERE"/client/radar/*.rad; do put "$f" "$CZ/addons/cs2_crosshair/radar/$(basename "$f")"; done
	[ -f "$CZ/addons/cs2_crosshair/crosshair.cfg" ] || put "$HERE/client/crosshair.cfg" "$CZ/addons/cs2_crosshair/crosshair.cfg"
	# Options > Multiplayer > Advanced: crosshair settings. Esc menu: Crosshair Builder.
	if [ ! -f "$ADDON/user.scr" ] || ! grep -q '"xhair_enabled"' "$ADDON/user.scr"; then
		if [ -f "$ADDON/user.scr" ]; then before_edit "$ADDON/user.scr"; else put "$CZ/user.scr" "$ADDON/user.scr"; fi
		awk -v ins="$HERE/game/user.scr.insert" '{ lines[NR] = $0 } END {
			last = NR; while (last > 0 && lines[last] !~ /^}/) last--
			for (i = 1; i < last; i++) print lines[i]
			while ((getline l < ins) > 0) print l
			for (i = last; i <= NR; i++) print lines[i] }' "$ADDON/user.scr" > "$TMP/user.scr"
		cp "$TMP/user.scr" "$ADDON/user.scr"
	fi
	MENU=$ADDON/resource/GameMenu.res
	if [ ! -f "$MENU" ] || ! grep -q 'xhair_builder' "$MENU"; then
		if [ -f "$MENU" ]; then before_edit "$MENU"; else put "$CZ/resource/GameMenu.res" "$MENU"; fi
		# Insert after the player list item: before item "6", else before the last "}".
		awk -v ins="$HERE/game/GameMenu.res.insert" '{ lines[NR] = $0 } END {
			at = 0; for (i = 1; i <= NR; i++) if (lines[i] ~ /^[[:space:]]*"6"[[:space:]]*$/) { at = i; break }
			if (!at) { at = NR; while (at > 0 && lines[at] !~ /^}/) at-- }
			for (i = 1; i < at; i++) print lines[i]
			while ((getline l < ins) > 0) print l
			for (i = at; i <= NR; i++) print lines[i] }' "$MENU" > "$TMP/GameMenu.res"
		cp "$TMP/GameMenu.res" "$MENU"
	fi
	say "Client add-on installed in czero_addon/cl_dlls/client.so (needs -addons, see below)."
fi

if [ "$WITH_TEXT" = 1 ]; then
	step "Menu text (buy menu prices, gun names)"
	while IFS=$'\t' read -r file command cost; do
		case $file in '#'* | '') continue ;; esac
		dest=$ADDON/resource/UI/$file
		if ! grep -qxF "file	$(rel "$dest")" "$MANIFEST" && ! grep -qxF "backup	$(rel "$dest")" "$MANIFEST"; then
			src=$GAME/cstrike/resource/UI/$file
			[ -f "$src" ] || { say "skipped $file (no stock file)"; continue; }
			put "$src" "$dest"
		fi
		awk -v cmd="$command" -v cost="$cost" '
			$1 == "\"command\"" && $2 == "\"" cmd "\"" { want = 1 }
			want && $1 == "\"cost\"" { sub(/"[0-9]*"[[:space:]]*$/, "\"" cost "\""); want = 0 }
			$1 == "}" { want = 0 }
			{ print }' "$dest" > "$TMP/res" && cp "$TMP/res" "$dest"
	done < "$HERE/game/buy_prices.tsv"
	# The tool runs on copies in a temporary folder. Only a good result goes into the
	# game: an empty or missing text file in czero_addon would remove all game text.
	N=$TMP/names
	if ! command -v python3 > /dev/null; then
		say "python3 not found: the gun names and price labels stay as in CZ."
	elif [ ! -f "$CZ/resource/czero_english.txt" ] || [ ! -f "$CZ/titles.txt" ]; then
		say "czero/resource/czero_english.txt or czero/titles.txt not found: the gun names stay as in CZ."
	elif mkdir -p "$N/czero/resource" \
		&& cp "$CZ/resource/czero_english.txt" "$N/czero/resource/" && cp "$CZ/titles.txt" "$N/czero/" \
		&& python3 -I "$HERE/tools/gen_weapon_names.py" "$N" > /dev/null 2>&1 \
		&& [ -s "$N/czero_addon/resource/czero_english.txt" ] && [ -s "$N/czero_addon/titles.txt" ]; then
		put "$N/czero_addon/resource/czero_english.txt" "$ADDON/resource/czero_english.txt"
		put "$N/czero_addon/titles.txt" "$ADDON/titles.txt"
		say "Gun names: 'CV-47 (AK-47)' and CS2 price labels in czero_addon."
	else
		say "The gun name tool failed: the gun names and price labels stay as in CZ."
	fi
fi

step "Client config"
put "$DIST/linux/czero-modernized-client.cfg" "$CZ/czero-modernized-client.cfg"
if [ "$WITH_BINDS" = 0 ]; then
	sed -i '/^bind /d' "$CZ/czero-modernized-client.cfg"
fi
add_block "$CZ/userconfig.cfg" "$MARK_BEGIN" "$MARK_END" "exec czero-modernized-client.cfg"

printf '%s\n' "$VERSION" > "$STATE/version.txt"
record file "$(rel "$STATE/version.txt")"

step "Done"
cat << EOF
czero-modernized $VERSION is installed.

Set these Steam launch options for Condition Zero
(Library > Condition Zero > Properties > Launch Options):

    -dll addons/metamod/dlls/metamod.so -addons -insecure

  -dll ...    loads Metamod (AMX Mod X and Bot Ear run in it)
  -addons     loads czero_addon (the client add-on and the menu text)
  -insecure   turns VAC off for your own server

ONLINE PLAY: remove all three options before you join a VAC server. The client
add-on changes the game client, and VAC can see that.

Remove the mod:  ./install.sh --uninstall
EOF
