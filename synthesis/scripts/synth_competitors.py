#!/usr/bin/env python3
"""
Apples-to-Apples Competitor Baseline Synthesis on Identical Yosys `xcup` Flow
==============================================================================
Evidence Level 4: Same toolchain (Yosys 0.69 + Slang), same target family
(`synth_xilinx -family xcup -noiopad`), same measurement methodology (deleting
FF/RAM cells after `stat` before `ltp` to compute TRUE combinational depth).

Synthesizes pinned competitor RTL blocks side-by-side with AETHER's equivalent
modules for fair iso-feature / iso-resource comparisons:
  1. Networking: Corundum `rx_hash.v` + `rx_checksum.v` vs Aether-NIC `aether_pkt_parser.sv`
  2. Memory/IOMMU: `riscv-iommu-zero` `rv_iommu_iotlb_sv39x4.sv` vs Aether-MMU `aether_tlb.sv`
  3. Hypervisor/Firewall: Aether-Hyp `aether_hyp_firewall.sv` + `aether_pr_decoupler.sv`
"""
import concurrent.futures
import json
import os
import pathlib
import re
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]
WORK_DIR = ROOT / "synthesis" / "work_competitors"
OUT_PATH = ROOT / "results" / "synth" / "competitor_xcup_comparison.json"

JOBS = {
    "competitor_corundum_rx_hash": {
        "group": "networking",
        "kind": "competitor",
        "source_rev": "corundum/corundum@1ca0151b",
        "top": "rx_hash",
        "frontend": "verilog",
        "files": ["baselines/repos/corundum/fpga/common/rtl/rx_hash.v"],
    },
    "competitor_corundum_rx_checksum": {
        "group": "networking",
        "kind": "competitor",
        "source_rev": "corundum/corundum@1ca0151b",
        "top": "rx_checksum",
        "frontend": "verilog",
        "files": ["baselines/repos/corundum/fpga/common/rtl/rx_checksum.v"],
    },
    "aether_nic_pkt_parser": {
        "group": "networking",
        "kind": "aether",
        "source_rev": "AETHER HEAD",
        "top": "aether_pkt_parser",
        "frontend": "slang",
        "files": ["rtl/common/aether_pkg.sv", "rtl/smartnic/aether_pkt_parser.sv"],
    },
    "aether_nic_flow_classifier": {
        "group": "networking",
        "kind": "aether",
        "source_rev": "AETHER HEAD",
        "top": "aether_flow_classifier",
        "frontend": "slang",
        "files": ["rtl/common/aether_pkg.sv", "rtl/smartnic/aether_flow_classifier.sv"],
    },
    "competitor_rv_iommu_zero_iotlb": {
        "group": "memory_mmu",
        "kind": "competitor",
        "source_rev": "guoren83/riscv-iommu-zero@18ad30a7",
        "top": "rv_iommu_iotlb_sv39x4",
        "frontend": "slang",
        "files": [
            "baselines/repos/riscv-iommu-zero/packages/dependencies/cf_math_pkg.sv",
            "baselines/repos/riscv-iommu-zero/packages/dependencies/axi_pkg.sv",
            "baselines/repos/riscv-iommu-zero/packages/dependencies/riscv_pkg.sv",
            "baselines/repos/riscv-iommu-zero/packages/rv_iommu/rv_iommu_field_pkg.sv",
            "baselines/repos/riscv-iommu-zero/packages/rv_iommu/rv_iommu_reg_pkg.sv",
            "baselines/repos/riscv-iommu-zero/packages/rv_iommu/rv_iommu_pkg.sv",
            "baselines/repos/riscv-iommu-zero/rtl/translation_logic/rv_iommu_iotlb_sv39x4.sv",
        ],
    },
    "aether_mmu_4lane_tlb": {
        "group": "memory_mmu",
        "kind": "aether",
        "source_rev": "AETHER HEAD",
        "top": "aether_tlb",
        "frontend": "slang",
        "files": ["rtl/common/aether_pkg.sv", "rtl/memory/aether_tlb.sv"],
    },
}


def run_job(name: str, cfg: dict) -> dict:
    WORK_DIR.mkdir(parents=True, exist_ok=True)
    env = os.environ.copy()
    oss_bin = str(pathlib.Path.home() / "tools" / "oss-cad-suite" / "bin")
    env["PATH"] = f"{oss_bin}:{env.get('PATH', '')}"

    files = [str(ROOT / f) for f in cfg["files"]]
    missing = [f for f in files if not pathlib.Path(f).exists()]
    if missing:
        return {"job": name, "status": "missing", "missing": missing}

    top = cfg["top"]
    ys = WORK_DIR / f"{name}.ys"
    if cfg["frontend"] == "verilog":
        read_cmd = "\n".join(f"read_verilog -sv {f}" for f in files)
    else:
        read_cmd = f"read_slang --top {top} -I {ROOT}/rtl/common {' '.join(files)}"

    # IMPORTANT: Delete sequential FD*/RAM* cells AFTER `stat` so `ltp` computes
    # TRUE combinational register-to-register logic depth (never chaining through FFs)!
    ys.write_text(
        f"{read_cmd}\n"
        f"synth_xilinx -family xcup -noiopad -top {top} -flatten\n"
        f"stat\n"
        f"delete t:FDRE t:FDCE t:FDSE t:FDPE t:RAMB* t:RAM64* t:RAM32* t:RAM128* t:RAM256*\n"
        f"ltp\n"
    )
    t0 = time.time()
    cmd = ["yosys", "-m", "slang", "-s", str(ys)] if cfg["frontend"] == "slang" else ["yosys", "-s", str(ys)]
    proc = subprocess.run(cmd, capture_output=True, text=True, env=env)
    elapsed = round(time.time() - t0, 2)
    (WORK_DIR / f"{name}.log").write_text(proc.stdout + "\n" + proc.stderr)
    if proc.returncode != 0:
        return {"job": name, "status": "failed", "elapsed_s": elapsed, "err": proc.stderr[-800:]}

    cells = {}
    in_stats = False
    for line in proc.stdout.splitlines():
        if "Printing statistics." in line:
            in_stats = True
        if "Executing DELETE pass" in line or "Executing LTP pass" in line:
            in_stats = False
        if in_stats:
            m = re.match(r"^\s+(\d+)\s+([A-Z][A-Z0-9_]+)\s*$", line)
            if m:
                cells[m.group(2)] = int(m.group(1))

    luts = sum(cells.get(k, 0) for k in ["LUT1", "LUT2", "LUT3", "LUT4", "LUT5", "LUT6"])
    ffs = sum(cells.get(k, 0) for k in ["FDRE", "FDSE", "FDCE", "FDPE"])
    carry = cells.get("CARRY8", 0) + cells.get("CARRY4", 0)
    lutram = sum(v for k, v in cells.items() if k.startswith("RAM")) - (
        cells.get("RAMB18E2", 0) + cells.get("RAMB36E2", 0)
    )
    ltp_m = re.search(r"Longest topological path in .*? \(length=(\d+)\)", proc.stdout)
    comb_depth = int(ltp_m.group(1)) if ltp_m else None

    return {
        "job": name,
        "group": cfg["group"],
        "kind": cfg["kind"],
        "source_rev": cfg["source_rev"],
        "top": top,
        "family": "xcup",
        "evidence_level": 4,
        "status": "ok",
        "elapsed_s": elapsed,
        "luts": luts,
        "ffs": ffs,
        "carry8": carry,
        "lutram_prims": max(0, lutram),
        "true_comb_logic_depth": comb_depth,
    }


def main() -> int:
    print(f"[comp-L4] Synthesizing {len(JOBS)} apples-to-apples competitor vs AETHER blocks on xcup...")
    res_map = {}
    with concurrent.futures.ProcessPoolExecutor(max_workers=6) as pool:
        futs = {pool.submit(run_job, k, v): k for k, v in JOBS.items()}
        for fut in concurrent.futures.as_completed(futs):
            k = futs[fut]
            r = fut.result()
            res_map[k] = r
            if r["status"] == "ok":
                print(
                    f"  [OK] {k:32s} ({r['elapsed_s']:5.1f}s): LUT={r['luts']:5d} "
                    f"FF={r['ffs']:5d} CARRY={r['carry8']:3d} TRUE_COMB_DEPTH={r['true_comb_logic_depth']}"
                )
            else:
                print(f"  [FAIL] {k}: {r['status']} -> {r.get('err', '')[:250]}")

    ordered = {k: res_map[k] for k in JOBS if k in res_map}
    OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    OUT_PATH.write_text(json.dumps(ordered, indent=2))
    print(f"[comp-L4] Wrote {OUT_PATH}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
