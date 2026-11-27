#!/usr/bin/env python3
"""Collect Woody's license and the notices for its bundled components."""
import pathlib
import shutil
import sys

root = pathlib.Path(__file__).resolve().parent.parent
destination = pathlib.Path(sys.argv[1])
destination.mkdir(parents=True, exist_ok=True)
sources = {
    "Woody.txt": root / "LICENSE",
    "DOMPurify-MPL.txt": root / "Editor/node_modules/dompurify/LICENSE-MPL",
    "QuickJS.txt": root / "Vendor/QuickJS/LICENSE",
    "OneDarkPro.txt": root / "Extensions/woody.theme/LICENSE.txt",
    "Solar.txt": root / "Vendor/Solar/LICENSE.txt",
    "Solar-Attribution.md": root / "Vendor/Solar/ATTRIBUTION.md",
    "VSCodeIcons-MIT.txt": root / "Vendor/VSCodeIcons/LICENSE-MIT.txt",
    "VSCodeIcons-CC-BY-SA-4.0.txt": root / "Vendor/VSCodeIcons/LICENSE-CC-BY-SA-4.0.txt",
    "VSCodeIcons-Attribution.md": root / "Vendor/VSCodeIcons/ATTRIBUTION.md",
}
for source in (root / "Editor/node_modules").glob("**/LICENSE"):
    name = str(source.parent.relative_to(root / "Editor/node_modules")).replace("/", "_")
    sources[f"{name}.txt"] = source
for name, source in sources.items():
    shutil.copyfile(source, destination / name)
shutil.copyfile(root / "THIRD_PARTY_NOTICES.md", destination / "README.md")
