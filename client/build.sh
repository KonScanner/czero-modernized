#!/usr/bin/env bash
# Build the client wrapper: 32-bit, no standard library. The game process
# already has libc loaded, so dlopen/fopen/... resolve at load time.
set -euo pipefail
cd "$(dirname "$0")"
gcc -m32 -O2 -std=gnu11 -fPIC -fvisibility=hidden -ffreestanding -fno-stack-protector \
	-fno-math-errno -mstackrealign -msse2 -mfpmath=sse -Wall -Wextra -Wno-unused-parameter \
	-shared -nostdlib -Wl,-soname,client.so \
	-o client.so cs2_crosshair.c
