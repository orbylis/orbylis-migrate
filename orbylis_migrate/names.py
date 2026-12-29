# orbylis-keep-file: this module is the old-to-new name map
"""What each old name became. Identifiers are mapped by rule; a program, unit or system path only when its new
name really exists, so that a file of the person's own that happens to say "oculus" is left alone."""
import json
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))


def _elementary():
    for path in (os.path.join(HERE, "elementary.json"), os.path.join(HERE, "..", "data", "elementary.json")):
        if os.path.exists(path):
            with open(path, encoding="utf-8") as handle:
                return json.load(handle)
    return {"ids": {}, "paths": {}}


_DATA = _elementary()
_SWAPS = {**_DATA["ids"], **_DATA["paths"]}
_ELEMENTARY = re.compile("|".join(
    re.escape(k) + ("" if k.endswith("/") else r"(?![A-Za-z0-9_-])") for k in sorted(_SWAPS, key=len, reverse=True))
    or r"(?!)")

_RULES = [(re.compile(old), new) for old, new in (
    # The panel took a new name of its own
    (r"com\.oculusdesktop\.wingpanel(?![.\w-])", "org.orbylis.panel"),
    (r"(?<![\w-])com\.oculusdesktop\.", "org.orbylis."),
    (r"(?<![\w-])com\.oculusdesktop(?![\w.-])", "org.orbylis"),
    (r"/com/oculusdesktop/", "/org/orbylis/"),
    (r"(?<![\w-])org\.oculus\.", "org.orbylis."),
    (r"X-Oculus-", "X-Orbylis-"),
)]

_PROGRAM = re.compile(r"(?<![\w/.-])oculus-[a-z0-9]+(?:-[a-z0-9]+)*")
_PATH = re.compile(r"/(?:usr|etc|var)/[^\s'\":;,\]\[()<>]*?oculus[^\s'\":;,\]\[()<>]*")


def identifiers(text):
    """App ids, D-Bus names, schema ids and dconf paths."""
    for pattern, new in _RULES:
        text = pattern.sub(new, text)
    return _ELEMENTARY.sub(lambda m: _SWAPS[m.group(0)], text)


def filename(name):
    """The new name of a file or folder of ours, or the name unchanged."""
    name = identifiers(name)
    return re.sub(r"^(\.?)(oculus)(?=$|[-_.])", r"\1orbylis", re.sub(r"^goa-oculus$", "goa-orbylis", name))


class Exists:
    """Whether the new program, unit or path is installed under the given root."""

    PLACES = ("usr/bin", "usr/libexec", "usr/lib/systemd/system", "usr/lib/systemd/user")

    def __init__(self, root="/"):
        self.root = root

    def path(self, path):
        return os.path.lexists(os.path.join(self.root, path.lstrip("/")))

    def program(self, name):
        return any(self.path(os.path.join(place, name)) or self.path(os.path.join(place, name + ".service"))
                   for place in self.PLACES)


def references(text, exists):
    """identifiers(), plus the programs, units and system paths whose new names are installed."""
    text = identifiers(text)

    def path(match):
        new = match.group(0).replace("oculus", "orbylis")
        return new if exists.path(new) else match.group(0)

    def program(match):
        new = "orbylis" + match.group(0)[len("oculus"):]
        return new if exists.program(new) else match.group(0)

    return _PROGRAM.sub(program, _PATH.sub(path, text))
