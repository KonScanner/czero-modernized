#!/usr/bin/env bash
# Build bot_ear_mm_i386.so: 32-bit, no standard library. The game process
# already has libc loaded, so open/mmap/snprintf/... resolve at load time.
set -euo pipefail
cd "$(dirname "$0")"
gcc -m32 -O2 -std=gnu11 -fPIC -fvisibility=hidden -ffreestanding -fno-stack-protector \
	-fno-math-errno -mstackrealign -Wall -Wextra -Wno-unused-parameter \
	-shared -nostdlib -Wl,--no-undefined-version -Wl,-soname,bot_ear_mm_i386.so \
	-o bot_ear_mm_i386.so bot_ear.c
