"""Make a core dump when the CZ game hangs.

Usage: python3 -I cz_hang_watch.py [--dry-run] [--limit SECONDS]

A healthy game main thread sleeps many times each second, so its voluntary
context switch count rises. When the count does not rise for --limit seconds,
the script sends SIGSEGV to the game, and systemd-coredump keeps the stack.
With --dry-run, the script only logs the longest time without a switch.
"""

import argparse
import os
import signal
import subprocess
import time
from pathlib import Path

LOG = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state")) / "cz_hang_watch.log"
POLL_SECONDS = 1.0
SECOND_SIGNAL_SECONDS = 5.0


def log(text: str) -> None:
    LOG.parent.mkdir(parents=True, exist_ok=True)
    with LOG.open("a") as out:
        out.write(f"{time.strftime('%F %T')} {text}\n")


def game_pid() -> int | None:
    found = subprocess.run(
        ["pgrep", "-x", "hl_linux"], capture_output=True, text=True, check=False
    ).stdout.split()
    return int(found[0]) if found else None


def voluntary_switches(pid: int) -> int | None:
    try:
        status = Path(f"/proc/{pid}/task/{pid}/status").read_text()
    except OSError:
        return None
    for line in status.splitlines():
        if line.startswith("voluntary_ctxt_switches"):
            return int(line.split()[1])
    return None


def watch(pid: int, limit: float, dry_run: bool) -> None:
    last_count, last_change, longest = voluntary_switches(pid), time.monotonic(), 0.0
    log(f"game {pid} started")
    while (count := voluntary_switches(pid)) is not None:
        now = time.monotonic()
        if count != last_count:
            last_count, last_change = count, now
        idle = now - last_change
        longest = max(longest, idle)
        if idle >= limit:
            log(f"game {pid}: no switch for {idle:.0f} s")
            if not dry_run:
                try:
                    os.kill(pid, signal.SIGSEGV)
                    log(f"game {pid}: sent SIGSEGV")
                    # A signal handler in the game can hold the first signal.
                    time.sleep(SECOND_SIGNAL_SECONDS)
                    if voluntary_switches(pid) is not None:
                        os.kill(pid, signal.SIGSEGV)
                        log(f"game {pid}: sent SIGSEGV again")
                except ProcessLookupError:
                    log(f"game {pid}: ended before the signal")
                return
            last_change = now
        time.sleep(POLL_SECONDS)
    log(f"game {pid} ended, longest time without a switch {longest:.1f} s")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--limit", type=float, default=20.0)
    args = parser.parse_args()
    while True:
        pid = game_pid()
        if pid is not None:
            watch(pid, args.limit, args.dry_run)
        time.sleep(POLL_SECONDS * 3)


if __name__ == "__main__":
    main()
