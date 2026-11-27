#!/usr/bin/env python3
"""Exercise the packaged command through Launch Services in an isolated Woody instance."""
import os
import plistlib
import signal
import subprocess
import tempfile
import time
from pathlib import Path


def app_pids(app):
    executable = str(app / "Contents/MacOS/Woody")
    processes = subprocess.check_output(["ps", "-axww", "-o", "pid=,comm="], text=True)
    pids = []
    for line in processes.splitlines():
        pid, command = line.split(maxsplit=1)
        if command == executable:
            pids.append(int(pid))
    return pids


def wait_for_tabs(domain, folder, *names):
    expected = [folder / name for name in names]
    deadline = time.monotonic() + 30
    preferences = {}
    while time.monotonic() < deadline:
        result = subprocess.run(["defaults", "export", domain, "-"], capture_output=True)
        if result.returncode == 0 and result.stdout:
            preferences = plistlib.loads(result.stdout)
            saved = preferences.get("Woody.lastWorkspace")
            if saved and Path(saved).resolve() == folder:
                tabs = preferences.get("Woody.tabs." + saved, [])
                if [Path(tab).resolve() for tab in tabs] == expected:
                    return
        time.sleep(0.1)
    raise AssertionError(f"Expected {folder} with tabs {expected}, got {preferences}")


def main():
    source = Path(os.environ.get("WOODY_APP_BUNDLE", Path(__file__).resolve().parents[1] / "dist/Woody.app"))
    domain = f"com.woody.cli-smoke.p{os.getpid()}"
    with tempfile.TemporaryDirectory(prefix="woody-cli-") as directory:
        root = Path(directory).resolve()
        app = root / "CLI Test.app"
        subprocess.run(["ditto", source, app], check=True)
        plist = app / "Contents/Info.plist"
        info = plistlib.loads(plist.read_bytes())
        info["CFBundleIdentifier"] = domain
        info["LSEnvironment"] = {"WOODY_DATA_DIR": str(root / "data")}
        plist.write_bytes(plistlib.dumps(info))
        subprocess.run(["codesign", "--force", "--sign", "-", app], check=True)

        cli = root / "woody"
        cli.symlink_to(app / "Contents/Resources/bin/woody")
        first, second = root / "First project", root / "Second project"
        first.mkdir()
        second.mkdir()
        for path in [first / "中文 notes.txt", first / "-draft.txt", second / "one.txt", second / "two.txt"]:
            path.write_text(path.name)

        try:
            subprocess.run([cli, "中文 notes.txt", ".", "--", "-draft.txt"], cwd=first, check=True)
            wait_for_tabs(domain, first, "中文 notes.txt", "-draft.txt")
            pids = app_pids(app)
            assert len(pids) == 1, pids

            subprocess.run([cli, second, second / "one.txt"], check=True)
            subprocess.run([cli, "two.txt"], cwd=second, check=True)
            wait_for_tabs(domain, second, "one.txt", "two.txt")
            subprocess.run([cli, "."], cwd=first, check=True)
            wait_for_tabs(domain, first, "中文 notes.txt", "-draft.txt")
            subprocess.run([cli], check=True)
            assert app_pids(app) == pids, "The command should reuse the running instance"
        finally:
            for pid in app_pids(app):
                os.kill(pid, signal.SIGTERM)
            subprocess.run(["defaults", "delete", domain], capture_output=True)
    print("CLI smoke passed: cold launch, project switches, file tabs and instance reuse")


if __name__ == "__main__":
    main()
