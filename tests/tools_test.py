"""Offline test of the Python tools: vdata reader, weapon tables, gen_weapon_names, fix_career_tasks.

A plain script (no pytest). The last line is TEST PASSED or TEST FAILED (n).
"""

import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
TOOLS = REPO / "tools"
sys.path.insert(0, str(TOOLS))

import compare_weapons
import cs2_recoil
import fix_career_tasks
import gen_crosshair_data
import gen_cs2_weapon_data
import gen_reload_animation_data
import gen_weapon_names
import vdata

fails = 0


def check(name: str, ok: bool, detail: str = "") -> None:
    global fails
    fails += not ok
    print(f"{'PASS' if ok else 'FAIL'}: {name}" + (f" ({detail})" if detail and not ok else ""))


def run_tool(tool: str, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run([sys.executable, "-I", str(TOOLS / tool), *args], capture_output=True, text=True,
                          check=False)


# ---------------------------------------------------------------- vdata

SAMPLE = """
\tweapon_one = 
\t{
\t\tm_flA = 1.5e-05
\t\tm_flB = .5
\t\tm_flC = [ -2.5, 3.25e+01 ]
\t\tm_nD = 12
\t\tm_bIsFullAuto = true
\t}
\tweapon_two = 
\t{
\t\tm_nD = 7
\t}
"""


def test_vdata() -> None:
    block = vdata.weapon_block(SAMPLE, "weapon_one")
    check("vdata reads an exponent", vdata.number(block, "m_flA") == 1.5e-05)
    check("vdata reads .5", vdata.number(block, "m_flB") == 0.5)
    check("vdata reads a pair, mode 0 and 1", (vdata.number(block, "m_flC", 0), vdata.number(block, "m_flC", 1)) == (-2.5, 32.5))
    check("vdata reads an integer", vdata.number(block, "m_nD") == 12.0)
    check("vdata flag", vdata.flag(block, "m_bIsFullAuto") and not vdata.flag(block, "m_bOther"))
    check("vdata explicit default", vdata.number(block, "m_flMissing", default=4.0) == 4.0)
    try:
        vdata.number(block, "m_flMissing")
        msg = ""
    except KeyError as e:
        msg = str(e)
    check("vdata names the weapon and the key of a missing value", "weapon_one.m_flMissing missing" in msg, msg)
    try:
        vdata.weapon_block(SAMPLE, "weapon_none")
        msg = ""
    except KeyError as e:
        msg = str(e)
    check("vdata names a missing weapon", "weapon_none missing" in msg, msg)
    try:
        cs2_recoil.parse_vdata(SAMPLE, "weapon_two")
        msg = ""
    except KeyError as e:
        msg = str(e)
    check("parse_vdata raises for a missing required key", "weapon_two.m_nRecoilSeed missing" in msg, msg)
    try:
        compare_weapons.cs2_values(SAMPLE, "weapon_two")
        msg = ""
    except KeyError as e:
        msg = str(e)
    check("cs2_values raises for a missing required key", "weapon_two." in msg and "missing" in msg, msg)


# ---------------------------------------------------------------- the weapon tables agree

PREFIX_ALIAS = {"mp5navy": "MP5N"}


def test_tables() -> None:
    cz = gen_cs2_weapon_data.CZ
    csw = gen_cs2_weapon_data.CSW
    check("CZ and CSW have the same guns", set(cz) == set(csw))
    by_id = {csw[name]: spec[0] for name, spec in cz.items()}
    check("GUNS (crosshair) = CSW id -> CS2 name of the weapon data table", gen_crosshair_data.GUNS == by_id)
    check("table sizes agree", gen_cs2_weapon_data.TABLE_SIZE == gen_crosshair_data.TABLE_SIZE
          == gen_reload_animation_data.ARRAY_SIZE)
    models = gen_reload_animation_data.WEAPON_MODELS
    same_ids = set(models) == set(csw.values())
    check("WEAPON_MODELS has the same ids", same_ids)
    inverse = {v: k for k, v in csw.items()}
    renamed = {"mp5": "mp5navy"}
    check("WEAPON_MODELS names agree", all(renamed.get(n, n) == inverse[i] for i, n in models.items()),
          str({i: n for i, n in models.items() if renamed.get(n, n) != inverse.get(i)}))

    compare = {name: (prefix, cs2) for name, prefix, cs2 in compare_weapons.WEAPONS}
    check("compare_weapons WEAPONS has the same guns", set(compare) == set(cz))
    check("compare_weapons CS2 names agree", all(compare[n][1] == cz[n][0] for n in cz if n in compare))
    prefix_of = {name: prefix for name, (prefix, _) in compare.items()}
    bad = {n: (compare_weapons.CZ_ARMOR_MULT.get(prefix_of[n], 1.0), cz[n][5]) for n in cz
           if n in prefix_of and compare_weapons.CZ_ARMOR_MULT.get(prefix_of[n], 1.0) != cz[n][5]}
    check("CZ armor multipliers agree", not bad, str(bad))
    unknown = set(compare_weapons.CZ_ARMOR_MULT) - set(prefix_of.values())
    check("CZ_ARMOR_MULT has no unknown gun", not unknown, str(unknown))


# ---------------------------------------------------------------- tools with a missing argument

def test_usage() -> None:
    for tool in ("cs2_recoil.py", "gen_crosshair_data.py", "gen_cs2_rules_data.py", "gen_cs2_weapon_data.py",
                 "compare_weapons.py", "vpk_extract.py", "fix_career_tasks.py"):
        proc = run_tool(tool)
        check(f"{tool} with no argument: usage and exit 2",
              proc.returncode == 2 and "Traceback" not in proc.stderr, f"rc={proc.returncode} {proc.stderr[-120:]!r}")


# ---------------------------------------------------------------- gen_weapon_names

LOC = ('"lang"\r\n{\r\n"Tokens"\r\n{\r\n'
       '"Cstrike_AK47"\t"CV-47"\r\n'
       '"cstrike_ak47price"\t"$2500"\r\n'
       '"Career_Weapon_Multi"\t"first CV-47\r\nsecond CV-47"\r\n'
       '"Other"\t"CV-47 stays"\r\n}\r\n}\r\n')
TITLES = "Cstrike_Foo\r\n{\r\nCV-47 in a title\r\n}\r\n"


def make_game(tmp: Path, titles: bool = True) -> Path:
    (tmp / "czero/resource").mkdir(parents=True)
    (tmp / "czero/resource/czero_english.txt").write_bytes(LOC.encode("utf-16"))
    if titles:
        (tmp / "czero/titles.txt").write_bytes(TITLES.encode("latin-1"))
    return tmp


def files_under(path: Path) -> list[Path]:
    return sorted(p for p in path.rglob("*") if p.is_file()) if path.exists() else []


def test_weapon_names() -> None:
    with tempfile.TemporaryDirectory() as t:
        game = make_game(Path(t), titles=False)
        proc = run_tool("gen_weapon_names.py", str(game))
        check("no titles.txt: exit 1, error message, no traceback",
              proc.returncode == 1 and "error:" in proc.stderr and "titles.txt" in proc.stderr
              and "Traceback" not in proc.stderr, f"rc={proc.returncode} {proc.stderr[-150:]!r}")
        check("no titles.txt: no file in czero_addon", not files_under(game / "czero_addon"),
              str(files_under(game / "czero_addon")))
    with tempfile.TemporaryDirectory() as t:
        game = make_game(Path(t))
        proc = run_tool("gen_weapon_names.py", str(game))
        out = game / "czero_addon/resource/czero_english.txt"
        text = out.read_bytes().decode("utf-16") if out.exists() else ""
        check("valid input: exit 0", proc.returncode == 0, proc.stderr[-150:])
        check("price changed", '"cstrike_ak47price"\t"$2700"' in text)
        check("name added", '"CV-47 (AK-47)"' in text.replace("\r", "") or "CV-47 (AK-47)" in text)
        check("multi-line value: both lines converted", text.count("CV-47 (AK-47)") == 3 and "CV-47 stays" in text, text)
        check("titles converted", "CV-47 (AK-47) in a title" in (game / "czero_addon/titles.txt").read_bytes().decode("latin-1"))
        check("no .new file is left", not [p for p in files_under(game / "czero_addon") if p.suffix == ".new"])
        first = {p: p.read_bytes() for p in files_under(game / "czero_addon")}
        run_tool("gen_weapon_names.py", str(game))
        second = {p: p.read_bytes() for p in files_under(game / "czero_addon")}
        check("a second run gives the same bytes", first == second)
        check("the stock files stay unchanged", (game / "czero/titles.txt").read_bytes() == TITLES.encode("latin-1"))
    with tempfile.TemporaryDirectory() as t:
        game = make_game(Path(t))
        proc = run_tool("gen_weapon_names.py", str(game), "--no-prices")
        text = (game / "czero_addon/resource/czero_english.txt").read_bytes().decode("utf-16")
        check("--no-prices keeps the stock price", proc.returncode == 0 and '"$2500"' in text and "$2700" not in text)
    once = gen_weapon_names.convert_localization(LOC)
    check("convert_localization is idempotent", gen_weapon_names.convert_localization(once) == once)


# ---------------------------------------------------------------- fix_career_tasks

CAREER = (b'"CareerGame"\r\n{\r\n// caf\xe9 note\r\n"de_dust"\r\n{\r\n'
          b"\t\"tasks\"\t\"'killwith 5 ak47' 'killwith 3 m4a1'\"\r\n}\r\n}\r\n")
CAREER_OK = CAREER.replace(b"ak47", b"m4a1")


def test_career() -> None:
    with tempfile.TemporaryDirectory() as t:
        root = Path(t)
        f = root / "CareerGameNormal.vdf"
        f.write_bytes(CAREER_OK)
        try:
            text, notes = fix_career_tasks.fix_file(f)
            same = text.encode("latin-1") == CAREER_OK and not notes
        except UnicodeError:
            same = False
        check("no matching task: the text equals the input byte for byte", same)
        proc = run_tool("fix_career_tasks.py", str(root), "--apply")
        check("no matching task, --apply: file unchanged, no .bak",
              proc.returncode == 0 and f.read_bytes() == CAREER_OK and not (root / "CareerGameNormal.vdf.bak").exists(),
              proc.stderr[-150:])
    with tempfile.TemporaryDirectory() as t:
        root = Path(t)
        f = root / "CareerGameNormal.vdf"
        f.write_bytes(CAREER)
        proc = run_tool("fix_career_tasks.py", str(root))
        check("without --apply the file is not changed", f.read_bytes() == CAREER and not (root / "CareerGameNormal.vdf.bak").exists())
        proc = run_tool("fix_career_tasks.py", str(root), "--apply")
        expected = CAREER.replace(b"'killwith 5 ak47'", b"'killwith 5 famas'")
        check("a change: only the task bytes differ (CRLF and 0xE9 kept)", proc.returncode == 0 and f.read_bytes() == expected,
              f"{proc.stderr[-150:]} {f.read_bytes()!r}")
        bak = root / "CareerGameNormal.vdf.bak"
        check("a change: .bak holds the original bytes", bak.exists() and bak.read_bytes() == CAREER)
        check("no .new file is left", not list(root.glob("*.new")))
        bak.write_bytes(b"first backup")
        f.write_bytes(CAREER)
        run_tool("fix_career_tasks.py", str(root), "--apply")
        check("an existing .bak is not overwritten", bak.read_bytes() == b"first backup")


def main() -> int:
    for test in (test_vdata, test_tables, test_usage, test_weapon_names, test_career):
        try:
            test()
        except Exception as exc:  # noqa: BLE001
            check(test.__name__, False, f"{type(exc).__name__}: {exc}")
    print("TEST PASSED" if not fails else f"TEST FAILED ({fails})")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
