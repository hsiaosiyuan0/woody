#!/usr/bin/env python3
"""Fetch the native compiler and matching standard library; never runs npm/Node."""
import io
import json
import os
import pathlib
import platform
import sys
import tarfile
import urllib.request

version = "7.0.2"
architecture = "arm64" if platform.machine() == "arm64" else "x64"
package = f"@typescript/typescript-darwin-{architecture}"
metadata = json.load(urllib.request.urlopen(f"https://registry.npmjs.org/{package}/{version}", timeout=30))
archive = urllib.request.urlopen(metadata["dist"]["tarball"], timeout=60).read()
destination = pathlib.Path(sys.argv[1])
destination.mkdir(parents=True, exist_ok=True)
with tarfile.open(fileobj=io.BytesIO(archive), mode="r:gz") as source:
    for member in source.getmembers():
        parts = pathlib.PurePosixPath(member.name).parts[1:]
        if not parts or ".." in parts or member.issym() or member.islnk():
            continue
        output = destination.joinpath(*parts)
        if member.isdir():
            output.mkdir(parents=True, exist_ok=True)
        elif member.isfile():
            output.parent.mkdir(parents=True, exist_ok=True)
            output.write_bytes(source.extractfile(member).read())
            output.chmod(member.mode & 0o777)
os.chmod(destination / "lib/tsc", 0o755)
print(f"Native TypeScript {version}: {destination}")
