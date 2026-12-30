#!/usr/bin/env python3
"""Puts vision.md into the built home page, in place of __VISION__.

    tools/vision.py vision.md dist/index.html

A blank line starts a paragraph. `**bold**` and `[words](address)` work, and
a paragraph that starts with a dash is the signature. Nothing else is markup,
so the words can be written without thinking about it.
"""

import html
import pathlib
import re
import sys

source, page = map(pathlib.Path, sys.argv[1:3])
paragraphs = []
for block in re.split(r"\n\s*\n", source.read_text(encoding="utf-8").strip()):
    text = html.escape(" ".join(block.split()), quote=True)
    text = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", text)
    text = re.sub(r"\[([^\]]+)\]\((https?://[^)\s]+)\)", r'<a href="\2">\1</a>', text)
    sign = ' class="sign"' if text[:1] in "—–-" else ""
    paragraphs.append(f"            <p{sign}>{text}</p>")

markup = page.read_text(encoding="utf-8")
if markup.count("__VISION__") != 1:
    sys.exit(f"{page}: expected __VISION__ once")
page.write_text(markup.replace("__VISION__", "\n".join(paragraphs).lstrip()), encoding="utf-8")
