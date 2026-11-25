#!/usr/bin/env python3
"""Validate design artifacts only; never launches an editor, toolchain or plugin."""
import json
import re
import struct
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
from urllib.parse import unquote, urlsplit

try:
    from jsonschema import Draft202012Validator, FormatChecker
except ImportError:
    sys.exit("Install scripts/requirements-design.txt in a venv, or use the uv command in README.md.")

ROOT = Path(__file__).resolve().parents[1]
errors = []


def require(condition, message):
    if not condition:
        errors.append(message)


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def unique(values, label):
    require(len(values) == len(set(values)), f"Duplicate {label}")


def check_when(text, label):
    # Parse the documented expression grammar; no evaluation, JS or host state.
    token = re.compile(r"\s*(\&\&|\|\||==|!=|!|\(|\)|'(?:[^'\\]|\\.)*'|\"(?:[^\"\\]|\\.)*\"|[A-Za-z_][A-Za-z0-9_]*)")
    items, offset = [], 0
    while offset < len(text):
        if not text[offset:].strip():
            break
        match = token.match(text, offset)
        if not match:
            raise ValueError(f"{label}: invalid when token at {offset}")
        items.append(match.group(1))
        offset = match.end()
    pos = 0
    known = {"editorFocus", "inputFocus", "terminalFocus", "suggestVisible", "paletteVisible", "editorLangId", "workspaceOpen", "debugState", "deviceConnected", "true", "false"}

    def peek():
        return items[pos] if pos < len(items) else None

    def take():
        nonlocal pos
        current = peek()
        pos += 1
        return current

    def atom():
        value = take()
        if value == "!":
            atom()
        elif value == "(":
            expression()
            if take() != ")":
                raise ValueError(f"{label}: unmatched parenthesis")
        elif value is None or not (value in known or value.startswith(("'", '"'))):
            raise ValueError(f"{label}: unknown context or missing operand: {value}")

    def comparison():
        atom()
        if peek() in ("==", "!="):
            take()
            atom()

    def conjunction():
        comparison()
        while peek() == "&&":
            take()
            comparison()

    def expression():
        conjunction()
        while peek() == "||":
            take()
            conjunction()

    expression()
    if pos != len(items):
        raise ValueError(f"{label}: trailing when tokens")


def main():
    paths = [p for p in ROOT.rglob("*.json") if not any(part.startswith(".") for part in p.relative_to(ROOT).parts)]
    data = {p: read_json(p) for p in paths}
    schema_paths = sorted((ROOT / "contracts").glob("*.schema.json"))
    validators = {}
    for path in schema_paths:
        schema = data[path]
        Draft202012Validator.check_schema(schema)
        validators[path] = Draft202012Validator(schema, format_checker=FormatChecker())
    unique([data[p]["$id"] for p in schema_paths], "schema ids")

    examples = sorted((ROOT / "contracts/examples").rglob("*.json"))
    for path in examples:
        body = data[path]
        schema_path = (ROOT / "contracts/build-artifact.schema.json") if path.name == "build-artifact.json" else (path.parent / body["$schema"]).resolve()
        require(schema_path in validators, f"Unknown example schema: {path.relative_to(ROOT)}")
        if schema_path not in validators:
            continue
        for error in validators[schema_path].iter_errors(body):
            errors.append(f"{path.relative_to(ROOT)}:{'/'.join(map(str, error.path))}: {error.message}")

    catalog = data[ROOT / "contracts/builtin-catalog.json"]
    require(catalog["status"] == "design-only", "Catalog must not imply installed capabilities")
    workspace = data[ROOT / "contracts/examples/settings/workspace.json"]
    folders = [folder["id"] for folder in workspace["folders"]]
    unique(folders, "workspace folder ids")
    for service in workspace["languageServices"]:
        require(service["providerId"] in catalog["languageProviders"], "Unknown language provider")
        require(service["toolchainId"] in catalog["toolchainSelections"], "Unknown language toolchain")
        require(service.get("folderId", folders[0]) in folders, "Unknown workspace folderId")

    task_list = data[ROOT / "contracts/examples/workspace/tasks.json"]["tasks"]
    unique([task["id"] for task in task_list], "task ids")
    tasks = {task["id"]: task for task in task_list}
    visiting, visited = set(), set()

    def visit(task_id):
        require(task_id in tasks, f"Missing task dependency {task_id}")
        if task_id not in tasks or task_id in visited:
            return
        if task_id in visiting:
            errors.append(f"Task cycle at {task_id}")
            return
        visiting.add(task_id)
        for dependency in tasks[task_id].get("dependsOn", []):
            visit(dependency)
        visiting.remove(task_id)
        visited.add(task_id)

    def closure(task_id):
        result, pending = set(), [task_id]
        while pending:
            current = pending.pop()
            if current in tasks and current not in result:
                result.add(current)
                pending.extend(tasks[current].get("dependsOn", []))
        return result

    for task in task_list:
        visit(task["id"])
        if task["kind"] == "provider":
            require(task["providerTask"]["providerId"] in catalog["buildProviders"], "Unknown build provider")
        for matcher in task.get("problemMatchers", []):
            require(matcher in catalog["problemMatchers"], f"Unknown matcher {matcher}")
        if "toolchainId" in task:
            require(task["toolchainId"] in catalog["toolchainSelections"], "Unknown task toolchain")

    launches = data[ROOT / "contracts/examples/workspace/launch.json"]["configurations"]
    unique([entry["id"] for entry in launches], "launch ids")
    for launch in launches:
        require(launch["type"] in catalog["debugAdapters"], "Unknown debug adapter")
        prelaunch = launch.get("preLaunchTask")
        if prelaunch:
            require(prelaunch in tasks, f"Missing preLaunchTask {prelaunch}")
        for task_id, role in re.findall(r"\$\{artifact:([^:}]+):([^}]+)\}", launch.get("program", "")):
            require(task_id in closure(prelaunch), f"Artifact task {task_id} outside launch dependency closure")
            require(bool(role), "Empty artifact role")

    theme = data[ROOT / "contracts/examples/settings/one-dark-pro.json"]
    tokens = data[ROOT / "docs/design/design-tokens.json"]
    require(theme["id"] == workspace["settings"]["appearance.theme"], "Default theme mismatch")
    for group in ("ui", "editor", "syntax"):
        require(theme[group] == tokens[group], f"Theme and design tokens differ: {group}")
    for reference in theme["semantic"].values():
        require(reference.removeprefix("syntax.") in theme["syntax"], f"Missing syntax token {reference}")

    bindings = data[ROOT / "contracts/examples/settings/keybindings.json"]["bindings"]
    for item in bindings:
        require(item["command"] in catalog["commands"], f"Unknown command {item['command']}")
        if "when" in item:
            check_when(item["when"], "settings keybinding")
    for path in examples:
        if path.name != "woody-plugin.json":
            continue
        plugin = data[path]
        for group, contributions in plugin["contributes"].items():
            if not isinstance(contributions, list):
                continue
            ids = [item["id"] for item in contributions if "id" in item]
            unique(ids, f"{plugin['id']} {group}")
            for item_id in ids:
                require(item_id == plugin["id"] or item_id.startswith(plugin["id"] + "."), f"Wrong plugin namespace {item_id}")
            for item in contributions:
                if "when" in item:
                    check_when(item["when"], str(path.relative_to(ROOT)))

    links_checked = 0
    for path in ROOT.rglob("*.md"):
        if ".git" in path.parts:
            continue
        text = re.sub(r"```.*?```", "", path.read_text(encoding="utf-8"), flags=re.S)
        for match in re.finditer(r"!?\[[^\]]*\]\(([^)]+)\)", text):
            target = match.group(1).strip().strip("<>")
            parsed = urlsplit(target)
            if parsed.scheme or not parsed.path:
                continue
            resolved = (path.parent / unquote(parsed.path)).resolve()
            require(resolved.exists(), f"Broken local link in {path.relative_to(ROOT)}: {target}")
            links_checked += 1

    svg = ROOT / "docs/design/woody-workspace.svg"
    node = ET.parse(svg).getroot()
    require(node.tag == "{http://www.w3.org/2000/svg}svg", "Invalid SVG root")
    png = (ROOT / "docs/design/woody-workspace.png").read_bytes()
    require(png[:8] == b"\x89PNG\r\n\x1a\n", "Invalid PNG signature")
    require(struct.unpack(">II", png[16:24]) == (1440, 960), "Unexpected preview dimensions")
    result = data[ROOT / "planning/performance-result.template.json"]
    require(result["status"] == "not-run" and result["passed"] is None, "Performance template implies measured success")

    if errors:
        print("Design validation failed:")
        for error in errors:
            print(f"- {error}")
        return 1
    print(f"PASS: {len(paths)} JSON files, {len(schema_paths)} schemas, {len(examples)} examples, {links_checked} local links, task/launch references, theme parity, SVG/PNG structure.")
    print("Scope: design artifacts only. No plugin entries, app behavior, LSP, build/debug, hardware or performance was executed.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, KeyError, OSError, ET.ParseError) as exc:
        sys.exit(f"Design validation failed: {exc}")
