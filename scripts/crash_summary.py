#!/usr/bin/env python3
"""The part of an .ips crash report that says why: python3 scripts/crash_summary.py <report.ips>

Prints the exception, the termination reason, the runtime's own message and the crashed thread's frames. Nothing else
of the report is printed (it holds paths and device identifiers, and this repository's logs are public).
"""

import json
import sys


def summary(text):
    """The lines for a report: its first line is a header, the rest one JSON object."""
    body = json.loads(text.split("\n", 1)[1])
    exception = body.get("exception") or {}
    ending = body.get("termination") or {}
    lines = [f"exception: {exception.get('type')} {exception.get('signal')} {exception.get('subtype', '')}".rstrip()]
    if ending:
        lines.append(f"termination: {ending.get('namespace')} {ending.get('indicator')} {' '.join(ending.get('reasons') or [])}".rstrip())
    for image, messages in (body.get("asi") or {}).items():
        lines += [f"{image}: {message}" for message in messages]
    images = body.get("usedImages") or []
    threads = [t for t in body.get("threads") or [] if t.get("triggered")]
    stacks = [("last exception", body.get("lastExceptionBacktrace") or [])]
    stacks += [(f"thread {t.get('name') or t.get('queue') or ''}", t.get("frames") or []) for t in threads]
    for title, frames in stacks:
        if frames:
            lines.append(f"{title}:")
        for frame in frames[:40]:
            index = frame.get("imageIndex", -1)
            image = images[index].get("name", "?") if 0 <= index < len(images) else "?"
            source = f" {frame['sourceFile']}:{frame.get('sourceLine')}" if frame.get("sourceFile") else ""
            lines.append(f"  {image} {frame.get('symbol', hex(frame.get('imageOffset', 0)))}{source}")
    return lines


if __name__ == "__main__":
    with open(sys.argv[1], encoding="utf-8") as report:
        print("\n".join(summary(report.read())))
