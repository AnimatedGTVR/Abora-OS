#!/usr/bin/env python3
"""Resolve pinned GitHub trees without following moving branches."""
import json
import pathlib
import subprocess

directory = pathlib.Path(__file__).resolve().parent
pins = json.loads((directory / "pins.json").read_text())
output = directory / "sources.json"
if output.exists():
    sources = json.loads(output.read_text())
    if set(sources) != set(pins):
        raise SystemExit("Source list disagrees with pins.json")
    for name, pin in pins.items():
        if any(sources[name].get(k) != v for k, v in pin.items()):
            raise SystemExit(f"Source revision mismatch for {name}")
        if not sources[name].get("narHash", "").startswith("sha256-"):
            raise SystemExit(f"Missing source hash for {name}")
else:
    sources = {}
    for name, pin in pins.items():
        ref = "github:{owner}/{repo}/{rev}".format(**pin)
        result = subprocess.run(
            ["nix", "flake", "prefetch", "--json", ref],
            check=True, capture_output=True, text=True,
        )
        info = json.loads(result.stdout)
        sources[name] = {**pin, "narHash": info["hash"]}
    output.write_text(json.dumps(sources, indent=2) + "\n")
