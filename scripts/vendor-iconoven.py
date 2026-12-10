#!/usr/bin/env python3
"""Vendor IconOven stroke icons as Letter symbolic icons.

Usage: scripts/vendor-iconoven.py ICONOVEN_DIR source.svg:letter-name [...]

Writes data/icons/hicolor/symbolic/actions/letter-NAME-symbolic.svg with the
recolourable foreground stroke GTK expects, and prints the meson and
gresource lines to add. Only stroke-drawn icons are accepted.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
DEST = ROOT / "data" / "icons" / "hicolor" / "symbolic" / "actions"
STROKE = ('stroke="url(&quot;#gpa:foreground&quot;) rgb(0,0,0)" '
          'class="transparent-fill foreground-stroke" gpa:stroke="foreground" gpa:fill="none"')


def convert(source: pathlib.Path, name: str) -> str:
    text = source.read_text()
    if 'fill="currentColor"' in text:
        sys.exit(f"{source.name}: filled shapes are not supported")
    inner = re.search(r"<svg[^>]*>(.*)</svg>", text, re.S)
    if not inner:
        sys.exit(f"{source.name}: no <svg> element")
    body = inner.group(1)
    elements = re.findall(r"<(?:path|circle|rect|line|polyline|polygon|ellipse)\b[^>]*/>", body)
    if not elements:
        sys.exit(f"{source.name}: no drawable elements")
    lines = []
    for element in elements:
        element = element.replace('stroke="currentColor"', STROKE)
        if 'fill="' not in element:
            element = element.replace("/>", ' fill="none"/>')
        lines.append("  " + element)
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        f"<!-- Letter — IconOven Stroke round ({source.name} → letter-{name}). "
        "MIT: data/icons/third_party/iconoven/LICENSE -->\n"
        '<svg xmlns="http://www.w3.org/2000/svg" xmlns:gpa="https://www.gtk.org/grappa" '
        'width="16" height="16" viewBox="0 0 24 24" fill="none" '
        'stroke-linecap="round" stroke-linejoin="round">\n'
        '  <g id="letter-optical-scale" transform="translate(12.0 12.0) scale(1.12) translate(-12.0 -12.0)">\n'
        + "\n".join(lines)
        + "\n  </g>\n</svg>\n"
    )


def main() -> None:
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    oven = pathlib.Path(sys.argv[1])
    for pair in sys.argv[2:]:
        src, name = pair.split(":", 1)
        out = DEST / f"letter-{name}-symbolic.svg"
        out.write_text(convert(oven / f"{src}.svg", name))
        print(f"    'icons/hicolor/symbolic/actions/letter-{name}-symbolic.svg',")
        print(f'    <file alias="icons/scalable/actions/letter-{name}-symbolic.svg">'
              f"letter-{name}-symbolic.svg</file>")


if __name__ == "__main__":
    main()
