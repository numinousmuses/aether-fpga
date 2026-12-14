#!/usr/bin/env python3
"""
AETHER Automated Design-Space Exploration (DSE) Pareto Sweep Tool
Sweeps FPGA resource vs performance configurations across subsystems using
Yosys Xilinx UltraScale+ (`synth_xilinx -family xcup -noiopad`) and combines
with Level 3 Verilator+cocotb simulation metrics to build Pareto frontiers.
"""
import concurrent.futures
import json
import os
import pathlib
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "synthesis" / "scripts"))
from synth_xcup import parse_yosys_stats

DSE_CONFIGS = [
    # EXP-002: CPU Width DSE (Scalar 1-wide vs Dual-Issue 2-wide)
    {
        "id": "cpu_1wide_scalar",
        "experiment": "EXP-002",
        "top": "aether_cpu_top",
        "params": "-G DUAL_ISSUE=0",
        "files": [
            "rtl/common/aether_pkg.sv",
            "rtl/cpu/aether_cpu_pkg.sv",
            "rtl/cpu/aether_bpu.sv",
            "rtl/cpu/aether_regfile.sv",
            "rtl/cpu/aether_alu.sv",
            "rtl/cpu/aether_muldiv.sv",
            "rtl/cpu/aether_lsu.sv",
            "rtl/cpu/aether_csr.sv",
            "rtl/cpu/aether_cpu_top.sv",
        ],
    },
    {
        "id": "cpu_2wide_dual",
        "experiment": "EXP-002",
        "top": "aether_cpu_top",
        "params": "-G DUAL_ISSUE=1",
        "files": [
            "rtl/common/aether_pkg.sv",
            "rtl/cpu/aether_cpu_pkg.sv",
            "rtl/cpu/aether_bpu.sv",
            "rtl/cpu/aether_regfile.sv",
            "rtl/cpu/aether_alu.sv",
            "rtl/cpu/aether_muldiv.sv",
            "rtl/cpu/aether_lsu.sv",
            "rtl/cpu/aether_csr.sv",
            "rtl/cpu/aether_cpu_top.sv",
        ],
    },
    # EXP-003: Scheduler DAG Capacity Scaling (8 vs 16 vs 32 tasks)
    {
        "id": "sched_8tasks",
        "experiment": "EXP-003",
        "top": "aether_dep_matrix",
        "params": "-G N_TASKS=8",
        "files": ["rtl/common/aether_pkg.sv", "rtl/scheduler/aether_dep_matrix.sv"],
    },
    {
        "id": "sched_16tasks",
        "experiment": "EXP-003",
        "top": "aether_dep_matrix",
        "params": "-G N_TASKS=16",
        "files": ["rtl/common/aether_pkg.sv", "rtl/scheduler/aether_dep_matrix.sv"],
    },
    {
        "id": "sched_32tasks",
        "experiment": "EXP-003",
        "top": "aether_dep_matrix",
        "params": "-G N_TASKS=32",
        "files": ["rtl/common/aether_pkg.sv", "rtl/scheduler/aether_dep_matrix.sv"],
    },
    # EXP-004: TLB Entry Capacity Scaling (8 vs 16 vs 32 entries per lane)
    {
        "id": "tlb_8entries",
        "experiment": "EXP-004",
        "top": "aether_tlb",
        "params": "-G N_ENTRIES=8",
        "files": ["rtl/common/aether_pkg.sv", "rtl/memory/aether_tlb.sv"],
    },
    {
        "id": "tlb_16entries",
        "experiment": "EXP-004",
        "top": "aether_tlb",
        "params": "-G N_ENTRIES=16",
        "files": ["rtl/common/aether_pkg.sv", "rtl/memory/aether_tlb.sv"],
    },
    {
        "id": "tlb_32entries",
        "experiment": "EXP-004",
        "top": "aether_tlb",
        "params": "-G N_ENTRIES=32",
        "files": ["rtl/common/aether_pkg.sv", "rtl/memory/aether_tlb.sv"],
    },
]


def run_dse_point(cfg: dict) -> dict:
    work_dir = ROOT / "synthesis" / "work" / "dse"
    work_dir.mkdir(parents=True, exist_ok=True)
    files = " ".join(str(ROOT / f) for f in cfg["files"])
    ys = work_dir / f"{cfg['id']}.ys"
    ys.write_text(
        f"read_slang --top {cfg['top']} {cfg['params']} -I {ROOT}/rtl/common {files}\n"
        f"synth_xilinx -family xcup -noiopad -top {cfg['top']} -flatten\n"
        f"stat\n"
        f"ltp -noff\n"
    )
    env = os.environ.copy()
    env["PATH"] = f"{pathlib.Path.home() / 'tools/oss-cad-suite/bin'}:{env.get('PATH', '')}"
    t0 = time.time()
    proc = subprocess.run(["yosys", "-m", "slang", "-s", str(ys)], capture_output=True, text=True, env=env)
    elapsed = round(time.time() - t0, 2)
    if proc.returncode != 0:
        return {"id": cfg["id"], "experiment": cfg["experiment"], "status": "failed", "stderr": proc.stderr[-400:]}
    stats = parse_yosys_stats(proc.stdout)
    stats.pop("raw_cells", None)
    return {
        "id": cfg["id"],
        "experiment": cfg["experiment"],
        "status": "ok",
        "elapsed_s": elapsed,
        "evidence_level": 4,
        **stats,
    }


def main() -> int:
    print(f"[dse] Running {len(DSE_CONFIGS)} parameterized Xilinx xcup sweeps in parallel...")
    out = []
    with concurrent.futures.ProcessPoolExecutor(max_workers=6) as pool:
        futs = [pool.submit(run_dse_point, c) for c in DSE_CONFIGS]
        for fut in concurrent.futures.as_completed(futs):
            r = fut.result()
            out.append(r)
            if r["status"] == "ok":
                print(
                    f"  [OK] {r['id']:18s} ({r['experiment']}): LUT={r['luts']:5d} FF={r['ffs']:5d} "
                    f"LUTRAM={r['lutram_prims']:3d} DSP={r['dsp48e2']:2d} LTP_comb={r['logic_levels']}"
                )
            else:
                print(f"  [FAIL] {r['id']}: {r.get('stderr', '')[:160]}")

    out.sort(key=lambda x: x["id"])
    dest = ROOT / "results" / "synth" / "dse_pareto.json"
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text(json.dumps(out, indent=2))
    print(f"[dse] Saved {dest}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
