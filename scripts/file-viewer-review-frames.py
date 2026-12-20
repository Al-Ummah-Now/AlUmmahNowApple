#!/usr/bin/env python3
"""Copy native screenshot attachments into the viewer review artifact without resizing."""
import json
import re
import shutil
import struct
import sys
from pathlib import Path

PATTERN = re.compile(r"store_(en|ar)_(dark|light)_(\d\d)_([a-z-]+)")
SCREENS = ("watch", "bell", "save", "report", "library", "history", "playlist", "clear-history", "guest",
           "playlist-edit")


def attachments(value):
    if isinstance(value, dict):
        if "exportedFileName" in value:
            yield value
        for child in value.values():
            yield from attachments(child)
    elif isinstance(value, list):
        for child in value:
            yield from attachments(child)


def main():
    source, output, device, *languages = sys.argv[1:]
    source, output = Path(source), Path(output)
    output.mkdir(parents=True, exist_ok=True)
    seen = set()
    for item in attachments(json.loads((source / "manifest.json").read_text())):
        filename = item["exportedFileName"]
        match = PATTERN.search(item.get("suggestedHumanReadableName") or "") or PATTERN.search(filename)
        if match:
            language, theme, number, screen = match.groups()
            name = f"{device}-{language}-{theme}-{number}-{screen}.png"
            image = source / filename
            if device == "mac":
                with image.open("rb") as png:
                    header = png.read(24)
                if len(header) != 24 or header[:8] != b"\x89PNG\r\n\x1a\n":
                    sys.exit(f"{name} is not a PNG")
                size = struct.unpack(">II", header[16:24])
                if size != (2560, 1600):
                    sys.exit(f"{name} has size {size}; expected a native 2560×1600 frame")
            shutil.copyfile(image, output / name)
            seen.add(name)
    expected = {
        f"{device}-{language}-{theme}-{number:02d}-{screen}.png"
        for language in languages
        for theme in ("dark", "light")
        for number, screen in enumerate(SCREENS, 1)
    }
    missing = sorted(expected - seen)
    if missing:
        sys.exit("Missing review frames: " + ", ".join(missing))
    print(f"Filed {len(expected)} {device} viewer review frames")


if __name__ == "__main__":
    main()
