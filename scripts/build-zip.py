#!/usr/bin/env python3
"""Builds dist/jellyfin.zip: the files mycelium loads (manifest, Lua, icon),
nothing else, with fixed dates and permissions so the same sources always give
the same archive byte for byte."""
import sys
import zipfile
from pathlib import Path

root = Path(__file__).resolve().parent.parent
files = sorted(["manifest.yaml", "icon.svg"] + [p.name for p in root.glob("*.lua")])
out = root / "dist" / "jellyfin.zip"
out.parent.mkdir(exist_ok=True)
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for name in files:
        info = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
        info.external_attr = 0o100644 << 16
        info.compress_type = zipfile.ZIP_DEFLATED
        z.writestr(info, (root / name).read_bytes())
print(f"{out.relative_to(root)}: {', '.join(files)}", file=sys.stderr)
