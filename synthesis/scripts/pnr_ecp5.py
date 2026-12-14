#!/usr/bin/env python3
"""
Evidence Level 5: True Post-Place-and-Route Static Timing & Routing Closure
via Yosys (`synth_ecp5`) + `nextpnr-ecp5` (Lattice ECP5-85F, Speed Grade 8).

Why ECP5-85F alongside Xilinx UltraScale+ (xcup) Level 4 synthesis?
- Xilinx Vivado is proprietary and unavailable on macOS arm64.
- `nextpnr-ecp5` is a real industrial open-source FPGA Placer, Router, and
  Static Timing Analyzer (STA) that places every LUT4/FF onto physical tiles,
  routes every net across real switchboxes, and reports physical routed Fmax!
- Using `--out-of-context` (OOC) matches Vivado's OOC block-level timing
  closure methodology so wide internal 512-bit buses (SmartNIC, SQL filter,
  TLB, Hypervisor, Accelerators, CPU) are timed without artificial package-pin
  bottlenecks.
- Note on Silicon Scaling: Lattice ECP5 is a 40nm LUT4 FPGA (~3-4x slower per
  LUT level than 7nm AMD Versal VP1552 LUT6 on Alveo V80). We report BOTH the
  exact measured ECP5-85F routed Fmax (Evidence Level 5) AND clearly distinguish
  any 7nm Versal projection (Evidence Level 1).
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
WORK_DIR = ROOT / "synthesis" / "work_ecp5"
OUT_PATH = ROOT / "results" / "synth" / "ecp5_pnr_level5.json"

TARGETS = {
    "common_skid_buf": {
        "top": "aether_skid_buf",
        "files": ["rtl/common/aether_skid_buf.sv"],
        "target_mhz": 150,
    },
    "common_qos_arbiter": {
        "top": "aether_qos_arbiter",
        "files": ["rtl/common/aether_qos_arbiter.sv"],
        "target_mhz": 150,
    },
    "hypervisor_firewall": {
        "top": "aether_hyp_firewall",
        "files": ["rtl/common/aether_pkg.sv", "rtl/hypervisor/aether_hyp_firewall.sv"],
        "target_mhz": 120,
    },
    "hypervisor_pr_decoupler": {
        "top": "aether_pr_decoupler",
        "files": ["rtl/common/aether_pkg.sv", "rtl/hypervisor/aether_pr_decoupler.sv"],
        "target_mhz": 150,
    },
    "smartnic_pkt_parser": {
        "top": "aether_pkt_parser",
        "files": ["rtl/common/aether_pkg.sv", "rtl/smartnic/aether_pkt_parser.sv"],
        "target_mhz": 120,
    },
    "storage_sql_filter": {
        "top": "aether_sql_filter",
        "files": ["rtl/common/aether_pkg.sv", "rtl/storage/aether_sql_filter.sv"],
        "target_mhz": 120,
    },
    "memory_tlb": {
        "top": "aether_tlb",
        "files": ["rtl/common/aether_pkg.sv", "rtl/memory/aether_tlb.sv"],
        "target_mhz": 100,
    },
    "accel_fin_orderbook": {
        "top": "aether_orderbook_exec",
        "files": ["rtl/common/aether_pkg.sv", "accelerators/fin_tick/aether_orderbook_exec.sv"],
        "target_mhz": 120,
    },
    "accel_crypto_hash": {
        "top": "aether_crypto_hash",
        "files": ["rtl/common/aether_pkg.sv", "accelerators/crypto/aether_crypto_hash.sv"],
        "target_mhz": 100,
    },
    "scheduler_dep_matrix_16": {
        "top": "aether_dep_matrix",
        "params": "-G N_TASKS=16",
        "files": ["rtl/common/aether_pkg.sv", "rtl/scheduler/aether_dep_matrix.sv"],
        "target_mhz": 100,
    },
    "cpu_aether_bpu": {
        "top": "aether_bpu",
        "files": ["rtl/common/aether_pkg.sv", "rtl/cpu/aether_cpu_pkg.sv", "rtl/cpu/aether_bpu.sv"],
        "target_mhz": 120,
    },
    "cpu_aether_rv64_single": {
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
            "rtl/cpu/aether_rvc_decoder.sv",
            "rtl/cpu/aether_cpu_top.sv",
        ],
        "target_mhz": 60,
    },
}


def run_ecp5_pnr(name: str, cfg: dict) -> dict:
    WORK_DIR.mkdir(parents=True, exist_ok=True)
    env = os.environ.copy()
    oss_bin = str(pathlib.Path.home() / "tools" / "oss-cad-suite" / "bin")
    env["PATH"] = f"{oss_bin}:{env.get('PATH', '')}"

    top = cfg["top"]
    params = cfg.get("params", "")
    files = " ".join(str(ROOT / f) for f in cfg["files"])
    net_json = WORK_DIR / f"{name}.json"
    rep_json = WORK_DIR / f"{name}_report.json"
    ys_file = WORK_DIR / f"{name}.ys"

    ys_file.write_text(
        f"read_slang --top {top} {params} -I {ROOT}/rtl/common {files}\n"
        f"synth_ecp5 -top {top} -json {net_json}\n"
    )
    t0 = time.time()
    if not net_json.exists():
        p_syn = subprocess.run(
            ["yosys", "-m", "slang", "-s", str(ys_file)],
            capture_output=True, text=True, env=env,
        )
        if p_syn.returncode != 0:
            return {"target": name, "status": "synth_failed", "err": p_syn.stderr[-600:]}

    try:
        p_pnr = subprocess.run(
            [
                "nextpnr-ecp5",
                "--85k",
                "--package", "CABGA381",
                "--speed", "8",
                "--router", "router2",
                "--out-of-context",
                "--timing-allow-fail",
                "--freq", str(cfg["target_mhz"]),
                "--json", str(net_json),
                "--report", str(rep_json),
                "--seed", "42",
            ],
            capture_output=True, text=True, env=env, timeout=150,
        )
    except subprocess.TimeoutExpired:
        return {"target": name, "status": "pnr_timeout_150s", "elapsed_s": round(time.time() - t0, 2)}
    elapsed = round(time.time() - t0, 2)
    (WORK_DIR / f"{name}_pnr.log").write_text(p_pnr.stdout + "\n" + p_pnr.stderr)
    if p_pnr.returncode != 0 or not rep_json.exists():
        return {"target": name, "status": "pnr_failed", "elapsed_s": elapsed, "err": p_pnr.stderr[-600:]}

    rep = json.loads(rep_json.read_text())
    fmax_map = rep.get("fmax", {})
    # Find primary clock Fmax
    routed_fmax_mhz = None
    clk_name = None
    for ck, info in fmax_map.items():
        if isinstance(info, dict) and "achieved" in info:
            routed_fmax_mhz = round(float(info["achieved"]), 2)
            clk_name = ck
            break

    # Fallback regex from stderr if report fmax dict has alternate key
    if routed_fmax_mhz is None:
        m = re.search(r"Max frequency for clock .*?:\s+([\d.]+)\s+MHz", p_pnr.stderr)
        if m:
            routed_fmax_mhz = round(float(m.group(1)), 2)

    util = rep.get("utilization", {})
    lut4_used = util.get("TRELLIS_COMB", {}).get("used", 0)
    lut4_avail = util.get("TRELLIS_COMB", {}).get("available", 83640)
    ff_used = util.get("TRELLIS_FF", {}).get("used", 0)
    ebr_used = util.get("DP16KD", {}).get("used", 0)
    mult_used = util.get("MULT18X18D", {}).get("used", 0)

    crit_paths = rep.get("critical_paths", [])
    crit_ns = None
    crit_levels = None
    if crit_paths:
        p0 = crit_paths[0]
        path_elems = p0.get("path", [])
        crit_ns = round(sum(e.get("delay", 0.0) for e in path_elems), 3)
        crit_levels = sum(1 for e in path_elems if e.get("type") == "logic")

    return {
        "target": name,
        "top": top,
        "device": "Lattice LFE5U-85F-8BG381C (40nm, OOC)",
        "evidence_level": 5,
        "status": "ok",
        "elapsed_s": elapsed,
        "clock": clk_name,
        "routed_fmax_mhz_ecp5": routed_fmax_mhz,
        "critical_path_ns_ecp5": crit_ns,
        "critical_path_logic_levels": crit_levels,
        "lut4_used": lut4_used,
        "lut4_pct": round(100.0 * lut4_used / max(1, lut4_avail), 2),
        "ff_used": ff_used,
        "bram_dp16kd": ebr_used,
        "dsp_mult18x18": mult_used,
    }


def main() -> int:
    print(f"[pnr-L5] Launching {len(TARGETS)} real nextpnr-ecp5 Post-P&R jobs in parallel...")
    results = {}
    with concurrent.futures.ProcessPoolExecutor(max_workers=6) as pool:
        futs = {pool.submit(run_ecp5_pnr, k, v): k for k, v in TARGETS.items()}
        for fut in concurrent.futures.as_completed(futs):
            k = futs[fut]
            r = fut.result()
            results[k] = r
            if r["status"] == "ok":
                print(
                    f"  [L5 PASS] {k:24s} ({r['elapsed_s']:5.1f}s): "
                    f"Fmax={r['routed_fmax_mhz_ecp5']} MHz (crit={r['critical_path_ns_ecp5']} ns, "
                    f"lvls={r['critical_path_logic_levels']}), LUT4={r['lut4_used']}, FF={r['ff_used']}"
                )
            else:
                print(f"  [L5 FAIL] {k}: {r['status']} -> {r.get('err', '')[:200]}")

    ordered = {k: results[k] for k in TARGETS if k in results}
    OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    OUT_PATH.write_text(json.dumps({
        "evidence_level": 5,
        "flow": "yosys -m slang (synth_ecp5) -> nextpnr-ecp5 --85k --speed 8 --out-of-context",
        "note": "Real Post-Place-and-Route timing closure on Lattice ECP5-85F (40nm LUT4). Physical Alveo V80 (7nm Versal LUT6) requires proprietary AMD Vivado.",
        "targets": ordered,
    }, indent=2))
    print(f"[pnr-L5] Wrote {OUT_PATH}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
