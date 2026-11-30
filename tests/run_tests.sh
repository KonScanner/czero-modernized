#!/usr/bin/env bash
# Offline tests of czero-modernized. Run after scripts/build.py.
#   - recoil view test (client add-on code, 64-bit host build)
#   - flash fuse test (Bot Team Flash throw solve)
#   - build, tools and radar generator tests (Python; the radar generator needs NumPy)
#   - radar render test: all radar files, all radar modes, offscreen OpenGL (EGL)
#   - installer test (fake game folder; downloads AMX Mod X and Metamod)
#   - load harness (only with CZ_GAME=<Half-Life folder>: it needs the real game client)
# Usage: tests/run_tests.sh [--no-installer] [--no-radar]
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
fails=0 RADAR=1 INSTALLER=1
for a in "$@"; do
	case $a in --no-installer) INSTALLER=0 ;; --no-radar) RADAR=0 ;; *) echo "unknown option $a"; exit 2 ;; esac
done
step() { printf '\n== %s\n' "$1"; }
bad() { echo "FAIL: $1"; fails=$((fails + 1)); }

step "Recoil view test"
if gcc -O1 -w "$ROOT/tests/recoil_test.c" -o "$W/recoil_test" -ldl -lm; then
	"$W/recoil_test" | tail -1 | tee "$W/recoil.log"
	[ "$(cat "$W/recoil.log")" = "TEST PASSED" ] || bad "recoil_test"
else
	bad "recoil_test does not build"
fi

step "Flash fuse test"
python3 -I "$ROOT/tests/flash_fuse_test.py" | tail -1 | tee "$W/flash.log"
[ "$(cat "$W/flash.log")" = "TEST PASSED" ] || bad "flash_fuse_test"

for t in build_test tools_test radar_gen_test; do
	step "Python test: $t"
	python3 -I "$ROOT/tests/$t.py" | tail -1 | tee "$W/$t.log"
	[ "$(cat "$W/$t.log")" = "TEST PASSED" ] || bad "$t"
done

if [ "$RADAR" = 1 ]; then
	step "Radar render test (all maps, all modes)"
	mkdir -p "$W/radar/czero/addons/cs2_crosshair" "$W/radar/strips"
	ln -s "$ROOT/client/radar" "$W/radar/czero/addons/cs2_crosshair/radar"
	maps=()
	for f in "$ROOT"/client/radar/*.rad; do
		n=$(basename "$f" .rad)
		[ "$n" = icons ] || maps+=("$n")
	done
	if gcc -O1 -w "$ROOT/tests/radar_render_test.c" -o "$W/radar_render_test" -ldl -lEGL -lGL; then
		(cd "$W/radar" && "$W/radar_render_test" "${maps[@]}" 2>&1) | awk '/FAIL|TEST|all maps/' | tee "$W/radar.log"
		tail -1 "$W/radar.log" | awk '$0 != "TEST PASSED" {exit 1}' || bad "radar_render_test"
	else
		bad "radar_render_test does not build"
	fi
fi

if [ "$INSTALLER" = 1 ]; then
	step "Installer test"
	"$ROOT/tests/installer_test.sh" | tail -1 | tee "$W/installer.log"
	[ "$(cat "$W/installer.log")" = "TEST PASSED" ] || bad "installer_test"
fi

if [ -n "${CZ_GAME:-}" ]; then
	step "Load harness (32-bit, real game client)"
	RT=$CZ_GAME/../SteamLinuxRuntime/steam-runtime
	mkdir -p "$W/hl/czero/addons"
	ln -s "$CZ_GAME/czero/cl_dlls" "$W/hl/czero/cl_dlls"
	ln -s "$CZ_GAME/czero/addons/cs2_crosshair" "$W/hl/czero/addons/cs2_crosshair"
	if gcc -m32 -O1 -no-pie -fno-pie -nostdlib -nostartfiles -fno-stack-protector -o "$W/harness" \
		"$ROOT/tests/harness.c" /usr/lib32/libc.so.6 -Wl,--dynamic-linker=/lib/ld-linux.so.2; then
		(cd "$W/hl" && LD_LIBRARY_PATH="$CZ_GAME:$RT/usr/lib/i386-linux-gnu:$RT/lib/i386-linux-gnu" \
			"$W/harness" "$ROOT/dist/linux/client.so" 2>&1) | tail -1 | tee "$W/harness.log"
		[ "$(cat "$W/harness.log")" = "TEST PASSED" ] || bad "harness"
	else
		bad "harness does not build"
	fi
fi

printf '\n== Result: %s\n' "$([ $fails -eq 0 ] && echo "ALL PASSED" || echo "$fails FAILED")"
exit $((fails > 0))
