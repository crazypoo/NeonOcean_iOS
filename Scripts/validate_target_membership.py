#!/usr/bin/env python3
"""Fail before Xcode builds if a Swift source is absent from its explicit target."""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
PROJECT = ROOT / "NeonOcean_iOS.xcodeproj/project.xcproj"
TARGETS = ("NeonOcean_iOS", "NeonOceanTests")


def load_project(path):
    # Xcode writes trailing commas. Preserve quoted strings verbatim.
    source = pathlib.Path(path).read_text(encoding="utf-8")
    source = re.sub(
        r'"(?:\\.|[^"\\])*"|,\s*(?=[}\]])',
        lambda match: match.group(0) if match.group(0).startswith('"') else match.group(0)[1:],
        source,
    )
    return json.loads(source)


def membership_errors(project, root):
    registered = {}
    errors = []

    def walk(nodes, parent=pathlib.PurePosixPath()):
        for node in nodes:
            path = parent / node.get("path", "")
            if path.suffix == ".swift":
                key = path.as_posix()
                if key in registered:
                    errors.append(f"Duplicate source reference: {key}")
                registered[key] = node.get("target-membership", [])
            walk(node.get("children", []), path)

    walk(project["files"])
    expected = {
        path.relative_to(root).as_posix(): target + "/compile-sources"
        for target in TARGETS
        for path in (root / target).rglob("*.swift")
        if path.is_file()
    }
    for path, target in sorted(expected.items()):
        if registered.get(path) != [target]:
            errors.append(f"{path}: expected [{target}], found {registered.get(path, 'unregistered')}")
    for path in sorted(registered.keys() - expected.keys()):
        if path.split("/")[0] in TARGETS:
            errors.append(f"Missing source on disk: {path}")
    return errors, len(expected)


def main():
    errors, count = membership_errors(load_project(PROJECT), ROOT)
    if errors:
        for error in errors:
            print(error, file=sys.stderr)
        return 1
    print(f"Swift target membership verified: {count} files.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
