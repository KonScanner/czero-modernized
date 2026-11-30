"""Read weapon values from the CS2 scripts/weapons.vdata text.

The tools share this module. A weapon block starts with a line "\\tweapon_x = " and ends at the
first line "\\t}". A value is a number, or a pair "[ a, b ]" (mode 0, mode 1).
"""

import re
from pathlib import Path

# A number with an optional exponent: 12, -0.5, .5, 1.5e-05.
NUMBER = r"-?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?"
REQUIRED = object()


def read_text(path) -> str:
    return Path(path).read_text(encoding="utf-8", errors="replace")


def weapon_block(text: str, name: str) -> str:
    """The text of one weapon block. Raise KeyError when the weapon is not in the file."""
    start = text.find(f"\n\t{name} = ")
    if start < 0:
        raise KeyError(f"{name} missing")
    end = text.find("\n\t}", start)
    if end < 0:
        raise KeyError(f"{name} block has no end")
    return text[start:end]


def weapon_name(block: str) -> str:
    found = re.match(r"\s*(\w+) =", block)
    return found.group(1) if found else "?"


def number(block: str, key: str, mode: int = 0, default=REQUIRED):
    """A number of a weapon block. A pair gives the value of the mode.

    Without a default, a missing key raises KeyError("<weapon>.<key> missing"). A default is for a key
    that is optional in the file.
    """
    pair = re.search(rf"\b{key} = \[ ({NUMBER}), ({NUMBER}) \]", block)
    if pair:
        return float(pair.group(1 + mode))
    one = re.search(rf"\b{key} = ({NUMBER})", block)
    if one:
        return float(one.group(1))
    if default is REQUIRED:
        raise KeyError(f"{weapon_name(block)}.{key} missing")
    return default


def flag(block: str, key: str) -> bool:
    """True when the block has "key = true"."""
    return re.search(rf"\b{key} = true", block) is not None
