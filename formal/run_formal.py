#!/usr/bin/env python3
"""Run all SymbiYosys formal verification suites and save results/formal/formal_summary.json."""
import json
import os
import pathlib
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[1]
FORMAL_DIR = ROOT / "formal"
OUT_PATH = ROOT / "results" / "formal" / "formal_summary.json"


def main() -> int:
    env = os.environ.copy()
    oss_bin = str(pathlib.Path.home() / "tools" / "oss-cad-suite" / "bin")
    env["PATH"] = f"{oss_bin}:{env.get('PATH', '')}"

    sby_files = sorted(
        p for p in FORMAL_DIR.rglob("*.sby")
        if p.name != "config.sby" and "work" not in p.parts
    )
    work_root = ROOT / "build" / "formal"
    work_root.mkdir(parents=True, exist_ok=True)
    results = []
    failed = 0
    for sby in sby_files:
        rel = str(sby.relative_to(ROOT))
        job_dir = work_root / (sby.parent.name + "_" + sby.stem)
        t0 = time.time()
        print(f"[formal] Running {rel} ...")
        proc = subprocess.run(
            ["sby", "-f", "-d", str(job_dir), str(sby.name)],
            cwd=str(sby.parent),
            capture_output=True,
            text=True,
            env=env,
        )
        elapsed = round(time.time() - t0, 2)
        ok = proc.returncode == 0
        status = "PASS" if ok else "FAIL"
        if not ok:
            failed += 1
            print(f"  -> FAIL ({elapsed}s)\n{proc.stdout[-800:]}\n{proc.stderr[-400:]}")
        else:
            print(f"  -> PASS ({elapsed}s)")
        results.append({"job": rel, "status": status, "elapsed_s": elapsed})

    OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    OUT_PATH.write_text(json.dumps({"total": len(results), "failed": failed, "jobs": results}, indent=2))
    print(f"[formal] Summary written to {OUT_PATH} ({len(results) - failed}/{len(results)} passed)")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
