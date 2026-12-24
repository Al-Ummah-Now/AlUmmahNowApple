#!/usr/bin/env python3
"""Files the exported review pictures of the widgets and the Admin app by folder and name (called by scripts/screenshots.sh).

    file-widget-frames.py <exported-attachments-dir> <out-dir>

An attachment named widgetframe__<folder>__<name> becomes <out>/<folder>/<name>.png. None at all fails.
"""
import importlib
import json
import pathlib
import re
import shutil
import sys

# xcresulttool ends an attachment's name with _<number>_<UUID>.<extension>.
NAME = re.compile(r"^widgetframe__([a-z0-9-]+)__([A-Za-z0-9-]+?)(?:_\d+_[0-9A-Fa-f-]{36})?(?:\.png)?$")


def main(args: list[str]) -> int:
    if len(args) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    source, out = map(pathlib.Path, args)
    attachments = importlib.import_module("file-screenshots").attachments
    count = 0
    for file, name in attachments(json.loads((source / "manifest.json").read_text())):
        match = NAME.match(name)
        if not match:
            continue
        folder = out / match.group(1)
        folder.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source / file, folder / f"{match.group(2)}.png")
        count += 1
    print(f"{count} widget pictures")
    return 0 if count else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
