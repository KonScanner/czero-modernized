#!/usr/bin/env python3
"""Build czero-modernized from mods.toml.

Usage:
  scripts/build.py [--amxx-dir DIR] [--no-client] [--check]

Steps:
  1. Check mods.toml against the sources (each plugin has a .sma file and an
     entry, each "requires" names an entry).
  2. Write dist/<platform>/: the plugin list (plugins-czero-modernized.ini), the
     cvar config (czero-modernized.cfg) and the client config
     (czero-modernized-client.cfg), for linux and for windows.
  3. With --amxx-dir (an AMX Mod X folder with scripting/amxxpc): compile the
     plugins into dist/plugins/. Without it, the step is skipped.
  4. Unless --no-client: build the Linux client add-on and Bot Ear with gcc -m32.
  5. Update the feature table in README.md, and write the web site to _site/.

--check: do not write README.md; exit with 1 if the table in README.md is not
current (for CI). It still writes dist/ and _site/.
"""

from __future__ import annotations

import argparse
import html
import json
import os
import shutil
import subprocess
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DIST = ROOT / "dist"
SITE_OUT = ROOT / "_site"
PLATFORMS = ("linux", "windows")
CATEGORIES = ("HUD", "Shooting", "Economy", "Movement", "Bots", "Fixes", "Tools")
REPO_URL = "https://github.com/KonScanner/czero-modernized"
SITE_URL = "https://konscanner.github.io/czero-modernized/"
TABLE_START = "<!-- features:start -->"
TABLE_END = "<!-- features:end -->"
GCC_FLAGS = [
    "-m32", "-O2", "-std=gnu11", "-fPIC", "-fvisibility=hidden", "-ffreestanding",
    "-fno-stack-protector", "-fno-math-errno", "-mstackrealign", "-Wall", "-Wextra",
    "-Wno-unused-parameter", "-Werror", "-shared", "-nostdlib",
]


def write(path: Path, text: str) -> None:
    """Write UTF-8 text with LF line ends, on every platform."""
    with path.open("w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def load_mods() -> list[dict]:
    with (ROOT / "mods.toml").open("rb") as f:
        mods = tomllib.load(f).get("mod", [])
    return sorted(mods, key=lambda m: (m.get("order", 0), str(m.get("id", ""))))


def check_mods(mods: list[dict]) -> list[str]:
    errors = []
    if not mods:
        errors.append("mods.toml: no [[mod]] entry")
    ids = {m["id"] for m in mods if "id" in m}
    if len(ids) != sum(1 for m in mods if "id" in m):
        errors.append("mods.toml: an id is used two times")
    sources = {p.stem for p in (ROOT / "plugins/scripting").glob("*.sma")}
    plugins = {m["id"] for m in mods if "id" in m and m.get("component") == "plugin"}
    errors += [f"mods.toml: no source plugins/scripting/{p}.sma" for p in sorted(plugins - sources)]
    errors += [f"plugins/scripting/{s}.sma: no entry in mods.toml" for s in sorted(sources - plugins)]
    for number, m in enumerate(mods, 1):
        label = m.get("id") or f"mods.toml entry {number}"
        for key in ("id", "name", "version", "kind", "component", "platforms", "category", "summary", "why"):
            if key not in m:
                errors.append(f"{label}: no '{key}'")
        if m.get("category") not in CATEGORIES:
            errors.append(f"{label}: unknown category {m.get('category')!r}")
        errors += [f"{label}: unknown platform {p!r}" for p in m.get("platforms", []) if p not in PLATFORMS]
        errors += [f"{label}: requires unknown {r!r}" for r in m.get("requires", []) if r not in ids]
        for pair in m.get("cvars", []):
            if len(pair) != 2:
                errors.append(f"{label}: a cvar entry is not [name, value]")
    return errors


def on(m: dict, platform: str) -> bool:
    return platform in m["platforms"]


def plugin_list(mods: list[dict], platform: str) -> str:
    lines = [
        "; czero-modernized plugins (made by scripts/build.py from mods.toml).",
        "; AMX Mod X loads this file after plugins.ini. A line that starts with ';' is off.",
        "",
    ]
    for m in mods:
        if m["component"] != "plugin" or not on(m, platform):
            continue
        lines.append(f"; {m['name']}: {m['summary']}")
        if m.get("note") and not m.get("default", True):
            lines.append(f"; {m['note']}")
        lines.append(("" if m.get("default", True) else ";") + f"{m['id']}.amxx")
    return "\n".join(lines) + "\n"


def cvar_config(mods: list[dict], platform: str) -> str:
    lines = [
        "// czero-modernized settings (made by scripts/build.py from mods.toml).",
        "// amxx.cfg runs this file. Change a value here, or in the console.",
        "",
    ]
    for m in mods:
        if not m.get("cvars") or not on(m, platform) or m["component"] == "client":
            continue
        lines.append(f"// {m['name']}: {m['summary']}")
        lines += [f"{name} {value}" for name, value in m["cvars"]]
        lines.append("")
    return "\n".join(lines)


def client_config(platform: str) -> str:
    text = (ROOT / "configs/czero-modernized-client.cfg").read_text(encoding="utf-8")
    out = []
    for line in text.splitlines():
        if line.startswith("//@linux "):
            if platform == "linux":
                out.append(line[len("//@linux "):])
            continue
        out.append(line)
    return "\n".join(out) + "\n"


def write_dist(mods: list[dict]) -> None:
    for platform in PLATFORMS:
        d = DIST / platform
        d.mkdir(parents=True, exist_ok=True)
        write(d / "plugins-czero-modernized.ini", plugin_list(mods, platform))
        write(d / "czero-modernized.cfg", cvar_config(mods, platform))
        write(d / "czero-modernized-client.cfg", client_config(platform))
        print(f"wrote dist/{platform}/")


def compile_plugins(mods: list[dict], amxx_dir: Path) -> None:
    compiler = amxx_dir / "scripting" / ("amxxpc.exe" if os.name == "nt" else "amxxpc")
    if not compiler.is_file():
        sys.exit(f"error: the AMX Mod X compiler {compiler} does not exist (--amxx-dir {amxx_dir})")
    out = DIST / "plugins"
    out.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, LD_LIBRARY_PATH=str(amxx_dir / "scripting"))
    failed = []
    for m in mods:
        if m["component"] != "plugin":
            continue
        src = ROOT / "plugins/scripting" / f"{m['id']}.sma"
        dest = out / f"{m['id']}.amxx"
        dest.unlink(missing_ok=True)  # a stale build must not count as a good build
        run = subprocess.run(
            [str(compiler), str(src), f"-i{amxx_dir / 'scripting/include'}", f"-o{dest}"],
            cwd=src.parent, env=env, capture_output=True, text=True, check=False,
        )
        text = run.stdout + run.stderr
        if run.returncode != 0 or not dest.is_file() or " : error " in text:
            failed.append(m["id"])
            print(text)
        for line in text.splitlines():
            if " : warning " in line:
                print(f"{m['id']}: {line.strip()}")
    if failed:
        sys.exit(f"plugins that do not compile: {', '.join(failed)}")
    print(f"compiled {len([m for m in mods if m['component'] == 'plugin'])} plugins into dist/plugins/")


def build_native() -> None:
    out = DIST / "linux"
    out.mkdir(parents=True, exist_ok=True)
    jobs = [
        (ROOT / "client/cs2_crosshair.c", out / "client.so", ["-msse2", "-mfpmath=sse", "-Wl,-soname,client.so"]),
        (ROOT / "metamod/bot_ear/bot_ear.c", out / "bot_ear_mm_i386.so",
         ["-Wl,--no-undefined-version", "-Wl,-soname,bot_ear_mm_i386.so"]),
    ]
    if shutil.which("gcc") is None:
        sys.exit("error: gcc is not installed (use --no-client to skip the client add-on and Bot Ear)")
    for src, dest, extra in jobs:
        subprocess.run(["gcc", *GCC_FLAGS, *extra, "-o", str(dest), str(src)], check=True)
        print(f"built {dest.relative_to(ROOT)}")


# ---------------------------------------------------------------- README and site

PLATFORM_LABEL = {"linux": "Linux", "windows": "Windows"}


def platform_text(m: dict) -> str:
    return " + ".join(PLATFORM_LABEL[p] for p in PLATFORMS if p in m["platforms"])


def feature_table(mods: list[dict]) -> str:
    rows = [TABLE_START, "", "| Feature | What it does | Platforms | Default |", "|---|---|---|---|"]
    for cat in CATEGORIES:
        for m in mods:
            if m["category"] != cat:
                continue
            default = "on" if m.get("default", True) else "off"
            kind = "" if m["kind"] == "own" else " (changed third-party)"
            summary = m["summary"].replace("|", "\\|")
            rows.append(f"| **{m['name']}**{kind} | {summary} | {platform_text(m)} | {default} |")
    rows += ["", TABLE_END]
    return "\n".join(rows)


def update_readme(mods: list[dict], check: bool) -> bool:
    path = ROOT / "README.md"
    text = path.read_text(encoding="utf-8")
    if TABLE_START not in text or TABLE_END not in text:
        print("error: the feature table markers not found in README.md")
        return False
    start, end = text.index(TABLE_START), text.index(TABLE_END) + len(TABLE_END)
    new = text[:start] + feature_table(mods) + text[end:]
    if check:
        return new == text
    write(path, new)
    print("updated the feature table in README.md")
    return True


def card(m: dict) -> str:
    badges = "".join(f'<span class="badge {p}">{PLATFORM_LABEL[p]}</span>' for p in m["platforms"])
    if not m.get("default", True):
        badges += '<span class="badge off">Off by default</span>'
    if m["kind"] != "own":
        badges += '<span class="badge third">Changed third-party</span>'
    details = "".join(f"<li>{html.escape(d)}</li>" for d in m.get("details", []))
    note = f'<p class="note">{html.escape(m["note"])}</p>' if m.get("note") else ""
    cvars = ""
    if m.get("cvars"):
        label = html.escape(f"Settings of {m['name']}", quote=True)
        cvars = (f'<details><summary>Settings</summary><pre tabindex="0" aria-label="{label}">'
                 + html.escape("\n".join(f"{n} {v}" for n, v in m["cvars"])) + "</pre></details>")
    credit = f'<p class="credit">{html.escape(m["credit"])}</p>' if m.get("credit") else ""
    return (
        f'<article class="card" id="{m["id"]}" aria-labelledby="{m["id"]}-title"><header>'
        f'<h4 id="{m["id"]}-title">{html.escape(m["name"])}</h4>'
        f'<span class="version">v{html.escape(m["version"])}</span></header>'
        f'<div class="badges">{badges}</div>'
        f'<p class="summary">{html.escape(m["summary"])}</p>'
        f'<p class="why">{html.escape(m["why"])}</p>'
        + (f"<ul>{details}</ul>" if details else "") + note + cvars + credit + "</article>"
    )


def write_site(mods: list[dict]) -> None:
    if SITE_OUT.exists():
        shutil.rmtree(SITE_OUT)
    shutil.copytree(ROOT / "site", SITE_OUT, ignore=shutil.ignore_patterns("index.html.in"))
    sections = []
    for cat in CATEGORIES:
        cards = [card(m) for m in mods if m["category"] == cat]
        if cards:
            sections.append(f'<section class="category" id="cat-{cat.lower()}"><h3>{cat}</h3>'
                            f'<div class="cards">{"".join(cards)}</div></section>')
    counts = {p: sum(1 for m in mods if p in m["platforms"]) for p in PLATFORMS}
    ld = {
        "@context": "https://schema.org", "@type": "SoftwareApplication",
        "name": "czero-modernized", "applicationCategory": "GameApplication",
        "operatingSystem": "Linux, Windows", "url": SITE_URL, "codeRepository": REPO_URL,
        "license": "https://www.gnu.org/licenses/gpl-3.0.html",
        "description": "CS2-style features for Counter-Strike: Condition Zero: radar, crosshair, "
                       "recoil, grenades, economy, smarter bots. AMX Mod X plugins and a Linux client add-on.",
        "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
    }
    page = (ROOT / "site/index.html.in").read_text(encoding="utf-8")
    page = (page.replace("@FEATURES@", "\n".join(sections))
            .replace("@COUNT_LINUX@", str(counts["linux"]))
            .replace("@COUNT_WINDOWS@", str(counts["windows"]))
            .replace("@JSONLD@", json.dumps(ld, indent=1))
            .replace("@REPO@", REPO_URL).replace("@SITE@", SITE_URL))
    write(SITE_OUT / "index.html", page)
    write(SITE_OUT / "robots.txt", f"User-agent: *\nAllow: /\nSitemap: {SITE_URL}sitemap.xml\n")
    write(SITE_OUT / "sitemap.xml",
          '<?xml version="1.0" encoding="UTF-8"?>\n'
          '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'
          f"<url><loc>{SITE_URL}</loc></url></urlset>\n")
    write(SITE_OUT / ".nojekyll", "")
    print(f"wrote _site/ ({len(mods)} features)")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--amxx-dir", type=Path, help="AMX Mod X folder with scripting/amxxpc")
    ap.add_argument("--no-client", action="store_true", help="do not build the Linux client add-on and Bot Ear")
    ap.add_argument("--check", action="store_true", help="fail if README.md is not current (dist/ and _site/ are still written)")
    args = ap.parse_args()

    try:
        mods = load_mods()
    except (OSError, tomllib.TOMLDecodeError) as e:
        print(f"error: mods.toml: {e}")
        return 1
    errors = check_mods(mods)
    for e in errors:
        print(f"error: {e}")
    if errors:
        return 1
    write_dist(mods)
    if args.amxx_dir:
        compile_plugins(mods, args.amxx_dir)
    if not args.no_client:
        build_native()
    if not update_readme(mods, args.check):
        print("error: the feature table in README.md is not current; run scripts/build.py")
        return 1
    write_site(mods)
    return 0


if __name__ == "__main__":
    sys.exit(main())
