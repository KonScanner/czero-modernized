"""Offline test of scripts/build.py: plugin compile checks, bad manifests, file encoding.

A plain script (no pytest). The last line is TEST PASSED or TEST FAILED (n).
"""

import contextlib
import importlib.util
import io
import os
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
BUILD = REPO / "scripts" / "build.py"

spec = importlib.util.spec_from_file_location("czm_build", BUILD)
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)

fails = 0


def check(name: str, ok: bool, detail: str = "") -> None:
    global fails
    fails += not ok
    print(f"{'PASS' if ok else 'FAIL'}: {name}" + (f" ({detail})" if detail and not ok else ""))


GOOD_MOD = """[[mod]]
id = "alpha"
name = "Alpha"
version = "1.0"
kind = "own"
component = "plugin"
platforms = ["linux", "windows"]
category = "Fixes"
summary = "One | two"
why = "Because."
"""


def make_root(tmp: Path, mods_toml: str, sources: tuple[str, ...] = ("alpha",)) -> None:
    (tmp / "plugins/scripting").mkdir(parents=True)
    for s in sources:
        (tmp / "plugins/scripting" / f"{s}.sma").write_text("// plugin\n", encoding="utf-8")
    (tmp / "mods.toml").write_text(mods_toml, encoding="utf-8")


@contextlib.contextmanager
def fake_root(tmp: Path):
    old = build.ROOT, build.DIST, build.SITE_OUT
    build.ROOT, build.DIST, build.SITE_OUT = tmp, tmp / "dist", tmp / "_site"
    try:
        yield
    finally:
        build.ROOT, build.DIST, build.SITE_OUT = old


def run_main(*argv: str) -> tuple[int | None, str, str]:
    """Run build.main(). Return (exit code or None when it raised, output, exception text)."""
    out = io.StringIO()
    old_argv = sys.argv
    sys.argv = ["build.py", *argv]
    try:
        with contextlib.redirect_stdout(out):
            code = build.main()
        return code, out.getvalue(), ""
    except SystemExit as e:
        return (e.code if isinstance(e.code, int) else 1), out.getvalue() + str(e.code), ""
    except Exception as e:  # noqa: BLE001
        return None, out.getvalue(), f"{type(e).__name__}: {e}"
    finally:
        sys.argv = old_argv


def fake_amxxpc(amxx: Path, script: str) -> None:
    scripting = amxx / "scripting"
    scripting.mkdir(parents=True)
    exe = scripting / "amxxpc"
    exe.write_text("#!/bin/sh\n" + script, encoding="utf-8")
    exe.chmod(0o755)


def test_compile() -> None:
    mods = [{"id": "alpha", "component": "plugin"}]
    with tempfile.TemporaryDirectory() as t, fake_root(Path(t)):
        tmp = Path(t)
        make_root(tmp, GOOD_MOD)
        stale = tmp / "dist/plugins/alpha.amxx"
        stale.parent.mkdir(parents=True)
        stale.write_bytes(b"old build")

        # A compiler that exits 1 with no message must fail the build, with a stale .amxx in place.
        fake_amxxpc(tmp / "amxx1", "exit 1\n")
        with contextlib.redirect_stdout(io.StringIO()):
            try:
                build.compile_plugins(mods, tmp / "amxx1")
                failed = False
            except SystemExit:
                failed = True
        check("compiler exit 1 with no message fails the build (stale .amxx)", failed)

        # A compiler that exits 0 and writes nothing must fail, too (the stale file must not count).
        stale.write_bytes(b"old build")
        fake_amxxpc(tmp / "amxx2", "exit 0\n")
        with contextlib.redirect_stdout(io.StringIO()):
            try:
                build.compile_plugins(mods, tmp / "amxx2")
                failed = False
            except SystemExit:
                failed = True
        check("compiler exit 0 with no new output fails the build (stale .amxx)", failed)

        # A good compiler writes the output (-o is the third argument).
        fake_amxxpc(tmp / "amxx3", 'for a in "$@"; do case $a in -o*) printf new > "${a#-o}";; esac; done\n')
        with contextlib.redirect_stdout(io.StringIO()):
            try:
                build.compile_plugins(mods, tmp / "amxx3")
                good = stale.read_bytes() == b"new"
            except SystemExit:
                good = False
        check("a working compiler passes", good)

        # No compiler: a clear message, no traceback.
        try:
            build.compile_plugins(mods, tmp / "no_such_dir")
            msg = None
        except SystemExit as e:
            msg = str(e.code)
        except Exception as e:  # noqa: BLE001
            msg = f"raised {type(e).__name__}"
        check("a missing compiler gives a clear message", bool(msg) and "raised" not in msg and "amxxpc" in msg, str(msg))


def test_manifest() -> None:
    cases = {
        "missing id": GOOD_MOD.replace('id = "alpha"\n', ""),
        "missing component": GOOD_MOD.replace('component = "plugin"\n', ""),
        "TOML syntax error": GOOD_MOD + "\nbroken = = 1\n",
        "no mod table": 'title = "x"\n',
    }
    for label, toml in cases.items():
        with tempfile.TemporaryDirectory() as t, fake_root(Path(t)):
            make_root(Path(t), toml)
            code, out, exc = run_main("--no-client")
            ok = code == 1 and "error:" in out and not exc
            check(f"manifest with {label}: exit 1, error line, no traceback", ok, f"code={code} exc={exc} out={out!r}")


def test_readme_markers() -> None:
    with tempfile.TemporaryDirectory() as t, fake_root(Path(t)):
        tmp = Path(t)
        make_root(tmp, GOOD_MOD)
        (tmp / "README.md").write_text("no markers here\n", encoding="utf-8")
        mods = build.load_mods()
        try:
            with contextlib.redirect_stdout(io.StringIO()) as out:
                ok = build.update_readme(mods, check=True)
            check("README without markers is reported", ok is False and "markers not found" in out.getvalue(), out.getvalue())
        except Exception as e:  # noqa: BLE001
            check("README without markers is reported", False, f"{type(e).__name__}: {e}")


def test_table_escape() -> None:
    mods = [{"id": "a", "name": "A", "kind": "own", "category": "Fixes", "platforms": ["linux"],
             "summary": "One | two"}]
    table = build.feature_table(mods)
    check("a | in a summary is escaped in the table", "One \\| two" in table, table)


ENCODING_CODE = """
import importlib.util, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location("b", sys.argv[1])
b = importlib.util.module_from_spec(spec); spec.loader.exec_module(b)
root = Path(sys.argv[2])
b.ROOT = root
b.DIST = root / "dist"
b.SITE_OUT = root / "_site"
mods = [{"id": "alpha", "name": "Alpha \\u00e9", "version": "1", "kind": "own", "component": "plugin",
         "platforms": ["linux", "windows"], "category": "Fixes", "summary": "S \\u00e9", "why": "W"}]
b.update_readme(mods, False)
b.write_dist(mods)
"""


def test_encoding() -> None:
    with tempfile.TemporaryDirectory() as t:
        tmp = Path(t)
        (tmp / "configs").mkdir()
        (tmp / "configs/czero-modernized-client.cfg").write_bytes("// café\n//@linux x\ny\n".encode())
        (tmp / "README.md").write_bytes(f"café\n{build.TABLE_START}\nold\n{build.TABLE_END}\n".encode())
        env = {k: v for k, v in os.environ.items() if not k.startswith("PYTHON")}
        env.update(LC_ALL="C", LANG="C", PYTHONCOERCECLOCALE="0", PYTHONUTF8="0")
        proc = subprocess.run([sys.executable, "-X", "utf8=0", "-c", ENCODING_CODE, str(BUILD), str(tmp)],
                              env=env, capture_output=True, text=True, check=False)
        readme = (tmp / "README.md").read_bytes()
        cfg = (tmp / "dist/linux/czero-modernized-client.cfg").read_bytes() if proc.returncode == 0 else b""
        ok = proc.returncode == 0 and "café".encode() in readme and "é".encode() in cfg and b"\r" not in cfg
        check("files are read and written as UTF-8 with LF in a C locale", ok, proc.stderr.strip().splitlines()[-1:].__str__())
    with tempfile.TemporaryDirectory() as t:
        path = Path(t) / "x.txt"
        build.write(path, "a\né\n")
        check("write() keeps LF and UTF-8", path.read_bytes() == "a\né\n".encode())


def test_check_help() -> None:
    check("--check help says it still writes dist/ and _site/", "dist/" in build.__doc__.split("--check", 2)[-1])


for test in (test_compile, test_manifest, test_readme_markers, test_table_escape, test_encoding, test_check_help):
    try:
        test()
    except Exception as exc:  # noqa: BLE001
        check(test.__name__, False, f"{type(exc).__name__}: {exc}")

if __name__ == "__main__":
    print("TEST PASSED" if not fails else f"TEST FAILED ({fails})")
    sys.exit(1 if fails else 0)
