#!/usr/bin/env python3
"""Import the default vscode-icons theme and its original SVGs from the release VSIX."""

import argparse
import hashlib
import json
import posixpath
from pathlib import Path, PurePosixPath
import subprocess
import zipfile


ROOT = Path(__file__).resolve().parent.parent
VENDOR = ROOT / "Vendor/VSCodeIcons"
ASSETS = ROOT / "Sources/WoodyApp/Resources/Editor/vscode-icons"
THEME = "extension/dist/src/vsicons-icon-theme.json"
VERSION = "13.0.0"
SHA256 = "0f38ea41a7a9395d79d2ca712b5930009416fa609b9a77f9eb90247125258983"
LANGUAGES_SHA256 = "6d9846dcd36c793d9bb4664aa04939a81a954118dc8e4a91461ba121210de52a"
DEFAULTS = ("file", "folder", "folderExpanded", "rootFolder", "rootFolderExpanded")
TABLES = (
    "fileNames", "fileExtensions", "languageIds",
    "folderNames", "folderNamesExpanded", "rootFolderNames", "rootFolderNamesExpanded",
)


def import_release(vsix: Path, languages_path: Path) -> int:
    if hashlib.sha256(vsix.read_bytes()).hexdigest() != SHA256:
        raise SystemExit(f"Expected the official vscode-icons {VERSION} VSIX (SHA-256 {SHA256})")
    if hashlib.sha256(languages_path.read_bytes()).hexdigest() != LANGUAGES_SHA256:
        raise SystemExit("Expected src/iconsManifest/languages.ts from the same vscode-icons revision")

    # The pinned module exports only the upstream language association data.
    languages = json.loads(subprocess.check_output([
        "bun", "-e",
        'import {pathToFileURL} from "node:url"; '
        'const {languages} = await import(pathToFileURL(Bun.argv.at(-1)).href); '
        'console.log(JSON.stringify(Object.values(languages)));',
        str(languages_path.resolve()),
    ]))

    with zipfile.ZipFile(vsix) as archive:
        upstream = json.loads(archive.read(THEME))
        definitions = upstream["iconDefinitions"]
        sources = {}

        def filename(icon):
            source = PurePosixPath(posixpath.normpath(posixpath.join(
                posixpath.dirname(THEME), definitions[icon]["iconPath"],
            )))
            if str(source.parent) != "extension/icons" or source.suffix != ".svg":
                raise ValueError(f"Unexpected icon path: {source}")
            sources[source.name] = str(source)
            return source.name

        def associations(config):
            result = {
                key: filename(icon)
                for key in DEFAULTS
                if (icon := config.get(key)) and definitions[icon]["iconPath"]
            }
            result.update({
                table: {key.lower(): filename(icon) for key, icon in config.get(table, {}).items()}
                for table in TABLES
            })
            language_icons = result["languageIds"]
            for language in languages:
                ids = language["ids"]
                if isinstance(ids, str):
                    ids = [ids]
                icon = next((language_icons[id] for id in ids if id in language_icons), None)
                if icon is None:
                    continue
                for key in language.get("knownFilenames", []):
                    result["fileNames"].setdefault(key.lower(), icon)
                for key in language.get("knownExtensions", []):
                    result["fileExtensions"].setdefault(key.lower(), icon)

            # Use the existing C++, GNU Make and Ninja artwork for these names in Woody.
            result["fileNames"].setdefault("makefile", language_icons["makefile"])
            for key in ("cc", "cxx"):
                result["fileExtensions"].setdefault(key, language_icons["cpp"])
            ninja_icon = result["fileNames"]["build.ninja"]
            result["fileExtensions"].setdefault("ninja", ninja_icon)
            for key in (".ninja_log", ".ninja_deps"):
                result["fileNames"].setdefault(key, ninja_icon)
            return result

        dark = associations(upstream)
        light_config = associations(upstream["light"])
        light = {key: light_config[key] for key in DEFAULTS if key in light_config and light_config[key] != dark[key]}
        for table in TABLES:
            overrides = {
                key: icon for key, icon in light_config[table].items()
                if icon != dark[table].get(key)
            }
            if overrides:
                light[table] = overrides

        VENDOR.mkdir(parents=True, exist_ok=True)
        ASSETS.mkdir(parents=True, exist_ok=True)
        for name, source in sorted(sources.items()):
            (ASSETS / name).write_bytes(archive.read(source))
        (VENDOR / "LICENSE-MIT.txt").write_bytes(archive.read("extension/LICENSE.txt"))
        manifest = json.dumps({"dark": dark, "light": light}, indent=2, sort_keys=True)
        (VENDOR / "theme.json").write_text(manifest + "\n", encoding="utf-8")
        return len(sources)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vsix", type=Path, help=f"official vscode-icons {VERSION} release archive")
    parser.add_argument("languages", type=Path, help="src/iconsManifest/languages.ts from that release")
    args = parser.parse_args()
    print(f"Imported {import_release(args.vsix, args.languages)} vscode-icons {VERSION} SVGs")
