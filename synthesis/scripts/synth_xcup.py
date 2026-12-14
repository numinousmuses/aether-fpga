#!/usr/bin/env python3
"""
Yosys Xilinx UltraScale+ (xcup) Synthesis & Resource Profiling Harness
Evidence Level 4: Post-Synthesis FPGA LUT6 / FDRE / RAMB36E2 / DSP48E2 / CARRY8 metrics.

Uses `yosys -m slang` (`read_slang`) so full SystemVerilog-2017/2023 packages,
packed structs, enums, and interfaces synthesize directly without lossy translation.
"""
import argparse
import concurrent.futures
import json
import os
import pathlib
import re
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]
RESULTS_DIR = ROOT / "results" / "synth"
WORK_DIR = ROOT / "synthesis" / "work"

# Target definitions: top module + SV file list (ordered with packages first)
TARGETS = {
    "common_skid": {
        "top": "aether_skid_buf",
        "files": ["rtl/common/aether_skid_buf.sv"],
        "subsystem": "common",
    },
    "common_arbiter": {
        "top": "aether_qos_arbiter",
        "files": ["rtl/common/aether_qos_arbiter.sv"],
        "subsystem": "common",
    },
    "cpu_aether_rv64": {
        "top": "aether_cpu_top",
        "files": [
            "rtl/common/aether_pkg.sv",
            "rtl/cpu/aether_cpu_pkg.sv",
            "rtl/cpu/aether_bpu.sv",
            "rtl/cpu/aether_regfile.sv",
            "rtl/cpu/aether_alu.sv",
            "rtl/cpu/aether_muldiv.sv",
            "rtl/cpu/aether_lsu.sv",
            "rtl/cpu/aether_csr.sv",
            "rtl/cpu/aether_rvc_decoder.sv",
            "rtl/cpu/aether_cpu_top.sv",
        ],
        "subsystem": "cpu",
    },
    "smartnic_aether_nic": {
        "top": "aether_nic_top",
        "files": [
            "rtl/common/aether_pkg.sv",
            "rtl/common/aether_skid_buf.sv",
            "rtl/common/aether_sync_fifo.sv",
            "rtl/smartnic/aether_pkt_parser.sv",
            "rtl/smartnic/aether_flow_classifier.sv",
            "rtl/smartnic/aether_qos_shaper.sv",
            "rtl/smartnic/aether_net2sched.sv",
            "rtl/smartnic/aether_transport_track.sv",
            "rtl/smartnic/aether_nic_top.sv",
        ],
        "subsystem": "smartnic",
    },
    "scheduler_aether_sched": {
        "top": "aether_sched_top",
        "files": [
            "rtl/common/aether_pkg.sv",
            "rtl/common/aether_qos_arbiter.sv",
            "rtl/scheduler/aether_dep_matrix.sv",
            "rtl/scheduler/aether_ready_queue.sv",
            "rtl/scheduler/aether_sched_top.sv",
        ],
        "subsystem": "scheduler",
    },
    "hypervisor_aether_hyp": {
        "top": "aether_hyp_top",
        "files": [
            "rtl/common/aether_pkg.sv",
            "rtl/hypervisor/aether_hyp_firewall.sv",
            "rtl/hypervisor/aether_pr_decoupler.sv",
            "rtl/hypervisor/aether_irq_virt.sv",
            "rtl/hypervisor/aether_hyp_top.sv",
        ],
        "subsystem": "hypervisor",
    },
    "storage_aether_store": {
        "top": "aether_store_top",
        "files": [
            "rtl/common/aether_pkg.sv",
            "rtl/common/aether_sync_fifo.sv",
            "rtl/storage/aether_nvme_ctrl.sv",
            "rtl/storage/aether_sql_filter.sv",
            "rtl/storage/aether_kv_engine.sv",
            "rtl/storage/aether_store_top.sv",
        ],
        "subsystem": "storage",
    },
    "memory_aether_mmu": {
        "top": "aether_mmu_top",
        "files": [
            "rtl/common/aether_pkg.sv",
            "rtl/common/aether_qos_arbiter.sv",
            "rtl/memory/aether_tlb.sv",
            "rtl/memory/aether_ptw.sv",
            "rtl/memory/aether_mem_qos.sv",
            "rtl/memory/aether_mmu_top.sv",
        ],
        "subsystem": "memory",
    },
    "soc_aether_top": {
        "top": "aether_soc_top",
        "files": [
            "rtl/common/aether_pkg.sv",
            "rtl/common/aether_skid_buf.sv",
            "rtl/common/aether_sync_fifo.sv",
            "rtl/common/aether_qos_arbiter.sv",
            "rtl/interconnect/aether_xbar.sv",
            "rtl/cpu/aether_cpu_pkg.sv",
            "rtl/cpu/aether_bpu.sv",
            "rtl/cpu/aether_regfile.sv",
            "rtl/cpu/aether_alu.sv",
            "rtl/cpu/aether_muldiv.sv",
            "rtl/cpu/aether_lsu.sv",
            "rtl/cpu/aether_csr.sv",
            "rtl/cpu/aether_rvc_decoder.sv",
            "rtl/cpu/aether_cpu_top.sv",
            "rtl/smartnic/aether_pkt_parser.sv",
            "rtl/smartnic/aether_flow_classifier.sv",
            "rtl/smartnic/aether_qos_shaper.sv",
            "rtl/smartnic/aether_net2sched.sv",
            "rtl/smartnic/aether_transport_track.sv",
            "rtl/smartnic/aether_nic_top.sv",
            "rtl/scheduler/aether_dep_matrix.sv",
            "rtl/scheduler/aether_ready_queue.sv",
            "rtl/scheduler/aether_sched_top.sv",
            "rtl/hypervisor/aether_hyp_firewall.sv",
            "rtl/hypervisor/aether_pr_decoupler.sv",
            "rtl/hypervisor/aether_irq_virt.sv",
            "rtl/hypervisor/aether_hyp_top.sv",
            "rtl/storage/aether_nvme_ctrl.sv",
            "rtl/storage/aether_sql_filter.sv",
            "rtl/storage/aether_kv_engine.sv",
            "rtl/storage/aether_store_top.sv",
            "rtl/memory/aether_tlb.sv",
            "rtl/memory/aether_ptw.sv",
            "rtl/memory/aether_mem_qos.sv",
            "rtl/memory/aether_mmu_top.sv",
            "accelerators/ai_vec/aether_vec_mac.sv",
            "accelerators/crypto/aether_crypto_hash.sv",
            "accelerators/fin_tick/aether_orderbook_exec.sv",
            "rtl/soc/aether_soc_top.sv",
        ],
        "subsystem": "soc",
    },
}


def parse_yosys_stats(log_text: str) -> dict:
    cells = {}
    in_stats = False
    for line in log_text.splitlines():
        if "Printing statistics." in line or ("=== " in line and "===" in line):
            in_stats = True
        if "Executing DELETE pass" in line or "Executing LTP pass" in line:
            in_stats = False
        if in_stats:
            # Yosys 0.69 format: "<count>   <CELL_NAME>"
            m_new = re.match(r"^\s+(\d+)\s+([A-Z][A-Z0-9_]+)\s*$", line)
            m_old = re.match(r"^\s+([A-Z][A-Z0-9_]+)\s+(\d+)\s*$", line)
            if m_new:
                cells[m_new.group(2)] = int(m_new.group(1))
            elif m_old:
                cells[m_old.group(1)] = int(m_old.group(2))
    luts = sum(cells.get(k, 0) for k in ["LUT1", "LUT2", "LUT3", "LUT4", "LUT5", "LUT6"])
    ffs = sum(cells.get(k, 0) for k in ["FDRE", "FDSE", "FDCE", "FDPE"])
    muxf = sum(cells.get(k, 0) for k in ["MUXF7", "MUXF8", "MUXF9"])
    carry = cells.get("CARRY8", 0) + cells.get("CARRY4", 0)
    lutram = sum(v for k, v in cells.items() if k.startswith("RAM")) - (
        cells.get("RAMB18E2", 0) + cells.get("RAMB36E2", 0)
    )
    bram18 = cells.get("RAMB18E2", 0) + cells.get("RAMB18E1", 0)
    bram36 = cells.get("RAMB36E2", 0) + cells.get("RAMB36E1", 0)
    dsp = cells.get("DSP48E2", 0) + cells.get("DSP48E1", 0)

    ltp_match = re.search(r"Longest topological path in .*? \(length=(\d+)\)", log_text)
    logic_levels = int(ltp_match.group(1)) if ltp_match else None

    # Conservative UltraScale+ / Versal post-synth Fmax analytical estimate from logic levels:
    # t_clk_est = 0.55 ns (clock skew + FF clk-to-q + setup) + logic_levels * 0.25 ns (LUT6 + avg net)
    est_fmax_mhz = None
    if logic_levels is not None and logic_levels > 0:
        t_ns = 0.55 + logic_levels * 0.25
        est_fmax_mhz = round(1000.0 / t_ns, 1)

    return {
        "luts": luts,
        "ffs": ffs,
        "muxf": muxf,
        "carry8": carry,
        "lutram_prims": max(0, lutram),
        "bram18": bram18,
        "bram36": bram36,
        "dsp48e2": dsp,
        "logic_levels": logic_levels,
        "est_post_synth_fmax_mhz_analytical": est_fmax_mhz,
        "raw_cells": cells,
    }


def run_target(name: str, cfg: dict) -> dict:
    WORK_DIR.mkdir(parents=True, exist_ok=True)
    RESULTS_DIR.mkdir(parents=True, exist_ok=True)
    files = [str(ROOT / f) for f in cfg["files"]]
    missing = [f for f in files if not pathlib.Path(f).exists()]
    if missing:
        return {"target": name, "status": "skipped_missing", "missing": missing}

    top = cfg["top"]
    ys_script = WORK_DIR / f"{name}.ys"
    file_args = " ".join(files)
    ys_script.write_text(
        f"read_slang --top {top} -I {ROOT}/rtl/common {file_args}\n"
        f"synth_xilinx -family xcup -noiopad -top {top} -flatten\n"
        f"stat\n"
        f"delete t:FDRE t:FDCE t:FDSE t:FDPE t:RAMB* t:RAM64* t:RAM32* t:RAM128* t:RAM256*\n"
        f"ltp\n"
    )
    t0 = time.time()
    env = os.environ.copy()
    oss_bin = str(pathlib.Path.home() / "tools" / "oss-cad-suite" / "bin")
    env["PATH"] = f"{oss_bin}:{env.get('PATH', '')}"

    proc = subprocess.run(
        ["yosys", "-m", "slang", "-s", str(ys_script)],
        capture_output=True,
        text=True,
        env=env,
    )
    elapsed = round(time.time() - t0, 2)
    log_path = WORK_DIR / f"{name}.log"
    log_path.write_text(proc.stdout + "\n" + proc.stderr)

    if proc.returncode != 0:
        return {
            "target": name,
            "top": top,
            "status": "failed",
            "elapsed_s": elapsed,
            "stderr_tail": proc.stderr[-1000:],
        }

    stats = parse_yosys_stats(proc.stdout)
    return {
        "target": name,
        "subsystem": cfg["subsystem"],
        "top": top,
        "family": "xcup",
        "evidence_level": 4,
        "status": "ok",
        "elapsed_s": elapsed,
        **stats,
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--all", action="store_true")
    parser.add_argument("targets", nargs="*")
    args = parser.parse_args()

    selected = list(TARGETS.keys()) if args.all or not args.targets else args.targets
    for t in selected:
        if t not in TARGETS:
            print(f"[error] unknown target: {t}")
            return 1

    print(f"[synth] Launching {len(selected)} Xilinx UltraScale+ (xcup) jobs in parallel...")
    summary = {}
    with concurrent.futures.ProcessPoolExecutor(max_workers=min(6, len(selected))) as pool:
        futs = {pool.submit(run_target, t, TARGETS[t]): t for t in selected}
        for fut in concurrent.futures.as_completed(futs):
            t = futs[fut]
            res = fut.result()
            summary[t] = res
            if res["status"] == "ok":
                print(
                    f"  [OK] {t:24s} ({res['elapsed_s']:5.1f}s): LUT={res['luts']:6d} FF={res['ffs']:6d} "
                    f"CARRY8={res['carry8']:4d} LUTRAM={res['lutram_prims']:4d} "
                    f"BRAM36={res['bram36']:2d} BRAM18={res['bram18']:2d} "
                    f"DSP={res['dsp48e2']:2d} LTP={res['logic_levels']} "
                    f"(est {res['est_post_synth_fmax_mhz_analytical']} MHz)"
                )
            else:
                print(f"  [FAIL] {t}: {res['status']} -> {res.get('stderr_tail', '')[:200]}")

    # Sort keys deterministically
    ordered = {k: summary[k] for k in selected if k in summary}
    out_file = RESULTS_DIR / "xcup_synthesis_summary.json"
    out_file.write_text(json.dumps(ordered, indent=2))
    print(f"[synth] Wrote {out_file}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
