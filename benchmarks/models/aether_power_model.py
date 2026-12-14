#!/usr/bin/env python3
"""
AETHER Analytical + Post-Synthesis FPGA Power & Energy-Efficiency Model
=======================================================================
Evidence Level 1 (Analytical Power Coefficients) driven by Evidence Level 4
(Measured Yosys `xcup` Post-Synthesis LUT6 / FF / LUTRAM / DSP48E2 counts).

IMPORTANT SCIENTIFIC INTEGRITY NOTICE:
  These values are analytical XPE-class power estimates (NOT Evidence Level 6
  physical board wattmeter / Versal SysMon measurements). Physical power
  requires a real AMD Alveo V80 card and Vivado `report_power` with SAIF
  switching activity.

Methodology (AMD Versal 7nm / UltraScale+ XPE-class typical 25% toggle rate):
  - Dynamic CLB LUT6 + routing:   0.045 mW / MHz / 1,000 LUTs (7nm Versal)
  - Dynamic Flip-Flop + clk tree: 0.018 mW / MHz / 1,000 FFs
  - Dynamic Distributed LUTRAM:   0.080 mW / MHz / 1,000 LUTRAMs
  - Dynamic DSP48E2/DSP58:        0.040 mW / MHz / DSP
  - Fixed I/O & Hard IP Active Power (Alveo V80 reference):
      * 2x 200G DCMAC + GTM transceivers: ~12.0 W
      * 32 GB HBM2e stack (active 400 GB/s): ~16.5 W
      * CPM5 PCIe Gen5 x8 (active NVMe P2P): ~4.5 W
      * Versal VP1552 static leakage (55 C): ~14.0 W
"""
import json
import pathlib

ROOT = pathlib.Path(__file__).resolve().parents[2]
SYNTH_PATH = ROOT / "results" / "synth" / "xcup_platform_consolidated.json"
OUT_PATH = ROOT / "results" / "models" / "power_energy_model.json"

COEFFS_7NM_VERSAL = {
    "mw_per_mhz_per_klut": 0.045,
    "mw_per_mhz_per_kff": 0.018,
    "mw_per_mhz_per_klutram": 0.080,
    "mw_per_mhz_per_dsp": 0.040,
}

FIXED_V80_W = {
    "versal_vp1552_static_leakage_55c_w": 14.0,
    "dcmac_200g_transceivers_w": 12.0,
    "hbm2e_32gb_active_w": 16.5,
    "cpm5_pcie_gen5_nvme_p2p_w": 4.5,
}


def estimate_dynamic_w(rec: dict, freq_mhz: float) -> float:
    luts = rec.get("luts", 0)
    ffs = rec.get("ffs", 0)
    lutram = rec.get("lutram", rec.get("lutram_prims", 0))
    dsp = rec.get("dsp48e2", 0)
    mw = freq_mhz * (
        (luts / 1000.0) * COEFFS_7NM_VERSAL["mw_per_mhz_per_klut"]
        + (ffs / 1000.0) * COEFFS_7NM_VERSAL["mw_per_mhz_per_kff"]
        + (lutram / 1000.0) * COEFFS_7NM_VERSAL["mw_per_mhz_per_klutram"]
        + dsp * COEFFS_7NM_VERSAL["mw_per_mhz_per_dsp"]
    )
    return round(mw / 1000.0, 4)


def main():
    synth = json.loads(SYNTH_PATH.read_text())
    freq_mhz = 400.0

    subs_map = synth["subsystems"]
    acc_map = synth["accelerators"]
    subsystems = [
        "subsystem_a_cpu_dual_issue",
        "subsystem_b_smartnic",
        "subsystem_c_scheduler",
        "subsystem_d_hypervisor",
        "subsystem_e_storage",
        "subsystem_f_mmu",
    ]
    per_sub = {}
    shell_dyn_w = 0.0
    for k in subsystems:
        rec = subs_map[k]
        w = estimate_dynamic_w(rec, freq_mhz)
        per_sub[k] = {
            "luts": rec["luts"],
            "ffs": rec["ffs"],
            "lutram": rec.get("lutram", 0),
            "dsp48e2": rec.get("dsp48e2", 0),
            "est_dynamic_power_w_at_400mhz": w,
        }
        shell_dyn_w += w
    for k, rec in acc_map.items():
        w = estimate_dynamic_w(rec, freq_mhz)
        per_sub[k] = {
            "luts": rec["luts"],
            "ffs": rec["ffs"],
            "lutram": rec.get("lutram", 0),
            "dsp48e2": rec.get("dsp48e2", 0),
            "est_dynamic_power_w_at_400mhz": w,
        }
        shell_dyn_w += w

    fixed_total_w = sum(FIXED_V80_W.values())
    total_board_w = round(shell_dyn_w + fixed_total_w, 2)

    # Energy per autonomous operation (at 400 MHz sustained datapath)
    # 1. Autonomous SmartNIC + Scheduler 200G minimum-frame / RPC rate = 200 Mpps (200M ops/s)
    nj_per_rpc_pkt = round((total_board_w / 200e6) * 1e9, 2)
    # 2. Conventional Host CPU + Server + NIC comparison (~220 W host server @ 15 Mpps DPDK)
    conventional_server_w = 220.0
    conventional_nj_per_rpc_pkt = round((conventional_server_w / 15e6) * 1e9, 2)

    report = {
        "evidence_level": "1/4 (Analytical XPE-class power model driven by Level 4 Yosys xcup cell counts; NOT Level 6 physical wattmeter)",
        "assumed_clock_mhz": freq_mhz,
        "coefficients_7nm_versal": COEFFS_7NM_VERSAL,
        "aether_soft_shell_dynamic_w": round(shell_dyn_w, 4),
        "per_subsystem_dynamic_w": per_sub,
        "fixed_v80_hard_ip_and_static_w": FIXED_V80_W,
        "total_estimated_v80_platform_w": total_board_w,
        "energy_efficiency_comparison": {
            "aether_200mpps_nj_per_autonomous_rpc": nj_per_rpc_pkt,
            "conventional_220w_host_15mpps_nj_per_rpc": conventional_nj_per_rpc_pkt,
            "estimated_energy_reduction_factor": round(conventional_nj_per_rpc_pkt / nj_per_rpc_pkt, 1),
        },
    }
    OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    OUT_PATH.write_text(json.dumps(report, indent=2))
    print(f"[power] Soft shell dynamic power @ 400 MHz : {shell_dyn_w:.3f} W")
    print(f"[power] Total estimated Alveo V80 board    : {total_board_w:.2f} W (incl. HBM2e + 200G DCMAC + static)")
    print(f"[power] Est. energy/RPC: {nj_per_rpc_pkt} nJ vs {conventional_nj_per_rpc_pkt} nJ conventional ({report['energy_efficiency_comparison']['estimated_energy_reduction_factor']}x)")
    print(f"[power] Wrote {OUT_PATH}")


if __name__ == "__main__":
    main()
