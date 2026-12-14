#!/usr/bin/env python3
"""Reproducibly clone pinned competitor reference repositories from baselines/manifest.json."""
import argparse
import json
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
MANIFEST = ROOT / "baselines" / "manifest.json"
REPOS_DIR = ROOT / "baselines" / "repos"


def main() -> int:
    parser = argparse.ArgumentParser(description="Fetch pinned baseline repositories.")
    parser.add_argument(
        "--only",
        nargs="*",
        default=["frost", "corundum", "Coyote", "microShell", "fpga-nvme-driver", "riscv-iommu-zero"],
        help="Subset of competitor names to clone (pass --all for every pinned repo).",
    )
    parser.add_argument("--all", action="store_true", help="Clone every repository in manifest.json")
    args = parser.parse_args()

    data = json.loads(MANIFEST.read_text())
    REPOS_DIR.mkdir(parents=True, exist_ok=True)

    targets = []
    for cat, entries in data["competitors"].items():
        for name, info in entries.items():
            if args.all or name in args.only:
                targets.append((cat, name, info["url"], info["head_sha"]))

    for cat, name, url, sha in targets:
        dest = REPOS_DIR / name
        if dest.exists():
            print(f"[skip] {name} already present at {dest}")
            continue
        print(f"[clone] {name} ({sha[:12]}) from {url}")
        subprocess.run(
            ["git", "clone", "--depth", "1", url, str(dest)],
            check=False,
        )
    return 0


if __name__ == "__main__":
    sys.exit(main())
