#!/usr/bin/env python3
"""Refresh or verify the offline iOS gameplay graph from a local Raspberry checkout.

This never modifies the scientific education catalog or any OTA manifest.
Usage: python3 Scripts/sync_food_web.py ../NeonOcean_Raspberry/godot/data/food_web_v1.json [--check]
"""
import argparse
import hashlib
import json
import re
from pathlib import Path

FIELDS = ("schemaVersion", "revision", "model", "diet", "feedingKind",
          "mutualism", "cleaning", "competition", "scavengers", "defense", "cooperative")
MODEL = Path(__file__).resolve().parents[1] / "NeonOcean_iOS/Infrastructure/Protocol/NOLifeModels.swift"

def validate(data):
    if data["schemaVersion"] != 1 or data["model"] != "curated_gameplay_approximation":
        raise ValueError("unsupported simulation graph")
    if not isinstance(data["revision"], int) or data["revision"] < 1:
        raise ValueError("invalid revision")
    ids = set(data["diet"])
    if not 1 <= len(ids) <= 512 or set(data["feedingKind"]) != ids:
        raise ValueError("invalid species coverage")
    def check(values, excluding=None):
        if not isinstance(values, list) or len(values) > 512 or len(set(values)) != len(values):
            raise ValueError("invalid edge list")
        if not set(values) <= ids or excluding in values:
            raise ValueError("unknown or self-referencing edge")
    for key, values in data["diet"].items():
        check(values, key)
    for key, values in data["defense"].items():
        if key not in ids:
            raise ValueError("unknown defense subject")
        check(values, key)
    for key in ("mutualism", "cleaning", "competition"):
        for pair in data[key]:
            if len(pair) != 2:
                raise ValueError("invalid pair")
            check(pair)
    for key in ("scavengers", "cooperative"):
        check(data[key])

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    raw = args.source.read_bytes()
    data = json.loads(raw)
    selected = {key: data[key] for key in FIELDS}
    validate(selected)
    blob = hashlib.sha1(b"blob " + str(len(raw)).encode("ascii") + b"\0" + raw).hexdigest()
    payload = json.dumps(selected, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    if '"""#' in payload or '\\#(' in payload:
        raise ValueError("unsafe Swift raw string")
    original = MODEL.read_text(encoding="utf-8")
    anchor = "nonisolated struct NOLifeRelationshipGraph:"
    head, sep, body = original.partition(anchor)
    if not sep:
        raise ValueError("missing graph model")
    body, n = re.subn(r'(static let sourceBlob = ")[0-9a-f]{40}(")', 
                      lambda m: m[1] + blob + m[2], body)
    if n != 1:
        raise ValueError("missing source fingerprint")
    body, n = re.subn(r'(let raw = #"""\n).*?(\n"""#)', 
                      lambda m: m[1] + payload + m[2], body, flags=re.S)
    if n != 1:
        raise ValueError("missing bundled graph")
    result = head + sep + body
    if args.check:
        if result != original:
            raise SystemExit("Offline gameplay graph is out of sync")
    elif result != original:
        MODEL.write_text(result, encoding="utf-8")
    print(f"graph revision={selected['revision']} species={len(selected['diet'])} "
          f"edges={sum(map(len, selected['diet'].values()))} source={blob}")

if __name__ == "__main__":
    main()
