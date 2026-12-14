"""
AETHER Full-System 10,000-Cycle Stress, Deadlock Freedom & Statistical Tail-Latency Suite
=========================================================================================
Evidence Level 3: Full-SoC Cycle-Accurate Verilator + cocotb RTL Simulation.

Simultaneously stresses ALL integrated subsystems on `aether_soc_top` for 10,000+ cycles:
  1. Bursty mixed network traffic (AI Vec MAC RPC + Financial Tick-to-Trade + malformed frames)
     under randomized Ethernet TX backpressure (`eth_tx_ready_i`) — verifying 100% result
     correctness, zero packet loss, and measuring exact statistical tail latency
     (min, median/p50, mean, p95, p99, p99.9, max, and p99-p50 jitter).
  2. Continuous adversarial multi-tenant DMA traffic on vFPGA Slot 1 (interleaving legal
     Tenant 1 accesses with spoofed `pd_id=0` out-of-bounds attacks into Tenant 0 memory)
     under randomized HBM backpressure — verifying ZERO cross-tenant memory leaks!
  3. Concurrent RV64 CPU loop submitting autonomous `X_AETHER` Crypto tasks (`aether.submit`
     / `aether.wait`) while networking and multi-tenant DMA run at load.
  4. Deadlock / livelock watchdog asserting continuous forward progress and clean drain.
"""
import math
import pathlib
import random
import statistics
import sys
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

ROOT = pathlib.Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from demonstrations.test_flagship_demos import SOC_SOURCES
from verification.sim_utils import run_verilator_test, save_sim_result
from verification.unit.test_smartnic import build_udp_frame_64b
from verification.unit.test_hypervisor import pack_mem_req
from verification.differential.rv64_asm import ADDI, SLLI, JAL, NOP, AETHER_SUBMIT, AETHER_WAIT


def percentile(sorted_vals: list[int], pct: float) -> float:
    if not sorted_vals:
        return 0.0
    k = (len(sorted_vals) - 1) * (pct / 100.0)
    f = math.floor(k)
    c = math.ceil(k)
    if f == c:
        return float(sorted_vals[int(k)])
    return sorted_vals[f] + (k - f) * (sorted_vals[c] - sorted_vals[f])


@cocotb.test()
async def cocotb_test_soc_10k_stress_and_tail_latency(dut):
    cocotb.start_soon(Clock(dut.clk, 2.5, unit="ns").start())
    rng = random.Random(20261214)

    # Reset & idle inputs
    dut.rst_n.value = 0
    dut.eth_rx_valid_i.value = 0
    dut.eth_rx_tdata_i.value = 0
    dut.eth_rx_tkeep_i.value = (1 << 64) - 1
    dut.eth_rx_tlast_i.value = 1
    dut.eth_tx_ready_i.value = 1
    dut.nvme_sq_ready_i.value = 1
    dut.nvme_cq_valid_i.value = 0
    dut.nvme_cqe_i.value = 0
    dut.ssd_rx_valid_i.value = 0
    dut.ssd_rx_tdata_i.value = 0
    dut.ssd_rx_tlast_i.value = 0
    dut.cpu_if_resp_valid_i.value = 0
    dut.cpu_if_resp_data_i.value = 0
    dut.hbm_req_ready_i.value = 1
    dut.hbm_resp_valid_i.value = 0
    dut.hbm_resp_i.value = 0
    dut.ptw_mem_req_ready_i.value = 1
    dut.ptw_mem_resp_valid_i.value = 0
    dut.ptw_mem_resp_data_i.value = 0
    dut.hyp_cfg_we_i.value = 0
    dut.hyp_cfg_pd_id_i.value = 0
    dut.hyp_cfg_active_i.value = 0
    dut.hyp_cfg_caps_i.value = 0
    dut.hyp_cfg_base_i.value = 0
    dut.hyp_cfg_limit_i.value = 0
    dut.hyp_cfg_quota_i.value = 0
    dut.hyp_slot_enable_i.value = 0
    for s in range(4):
        dut.hyp_slot_pd_i[s].value = 0
    dut.tenant_slot1_req_valid_i.value = 0
    dut.tenant_slot1_req_i.value = 0
    dut.mmu_pt_cfg_we_i.value = 0
    dut.mmu_pt_cfg_pd_i.value = 0
    dut.mmu_pt_cfg_root_ppn_i.value = 0
    dut.stor_ns_cfg_we_i.value = 0
    dut.stor_ns_cfg_id_i.value = 0
    dut.stor_ns_cfg_pd_i.value = 0
    dut.stor_sql_en_i.value = 1
    dut.stor_sql_op_i.value = 4
    dut.stor_sql_imm_i.value = 500
    dut.fin_cfg_we_i.value = 0
    dut.fin_cfg_sym_i.value = 0
    dut.fin_cfg_limit_price_i.value = 0

    for _ in range(4):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    # One-time provisioning:
    # Tenant 0 (CPU): [0x0000..0x0FFF], Tenant 1 (Slot 1): [0x1000..0x1FFF]
    dut.hyp_cfg_we_i.value = 1
    dut.hyp_cfg_pd_id_i.value = 0
    dut.hyp_cfg_active_i.value = 1
    dut.hyp_cfg_caps_i.value = 0xFF
    dut.hyp_cfg_base_i.value = 0x0000
    dut.hyp_cfg_limit_i.value = 0x0FFF
    dut.hyp_cfg_quota_i.value = 0xFFFF
    await RisingEdge(dut.clk)

    dut.hyp_cfg_pd_id_i.value = 1
    dut.hyp_cfg_base_i.value = 0x1000
    dut.hyp_cfg_limit_i.value = 0x1FFF
    await RisingEdge(dut.clk)
    dut.hyp_cfg_we_i.value = 0

    dut.hyp_slot_pd_i[0].value = 0
    dut.hyp_slot_pd_i[1].value = 1
    dut.hyp_slot_enable_i.value = 0b0011
    dut.fin_cfg_we_i.value = 1
    dut.fin_cfg_sym_i.value = 3
    dut.fin_cfg_limit_price_i.value = 1000
    await RisingEdge(dut.clk)
    dut.hyp_slot_enable_i.value = 0
    dut.fin_cfg_we_i.value = 0

    # RV64 program looping X_AETHER submits to ENG_CRYPTO (rs1[34:32] = 2) + waits!
    prog = [
        ADDI(1, 0, 2),             # 0x00: x1 = 2 (ENG_CRYPTO)
        SLLI(1, 1, 32),            # 0x04: x1 = 2 << 32 (engine=2, dep_mask=0)
        ADDI(2, 0, 0x123),         # 0x08: x2 = payload
        NOP(),                     # 0x0C: align loop header to 8B boundary (0x10)
        # Loop at 0x10:
        AETHER_SUBMIT(3, 1, 2),    # 0x10: submit crypto task -> task_id in x3
        AETHER_WAIT(4, 3),         # 0x14: wait for task_id x3
        ADDI(5, 5, 1),             # 0x18: loop counter x5++ (slot 0 -> cpu_commit0)
        ADDI(2, 2, 1),             # 0x1C: increment payload (dual-issued in slot 1!)
        JAL(0, -16),               # 0x20: jump back to 0x10
        NOP(),
    ]
    imem = {i * 4: w for i, w in enumerate(prog)}

    # Trackers
    in_flight_pkts = []        # list of (inject_cycle, expected_result, kind)
    rpc_latencies = []
    fin_latencies = []
    malformed_sent = 0
    valid_pkts_sent = 0
    valid_pkts_recv = 0
    tenant1_legal_sent = 0
    tenant1_attacks_sent = 0
    hbm_txns_observed = 0
    cpu_x_aether_loops = 0
    last_progress_cyc = 0

    TOTAL_CYCLES = 10000
    STOP_INJECT_CYC = 9400

    # Pending AXI4-Stream ingress beat (held strictly until eth_rx_ready_o == 1!)
    pending_rx = None  # tuple: (pkt_word, exp_res_or_None, kind)

    for cyc in range(TOTAL_CYCLES):
        # 1. Serve RV64 CPU instruction fetch (64-bit dual-fetch bundle)
        if int(dut.cpu_if_req_valid_o.value):
            pc = int(dut.cpu_if_req_pc_o.value) & ~0x7
            w0 = imem.get(pc, 0x00000013)
            w1 = imem.get(pc + 4, 0x00000013)
            dut.cpu_if_resp_valid_i.value = 1
            dut.cpu_if_resp_data_i.value = w0 | (w1 << 32)
        else:
            dut.cpu_if_resp_valid_i.value = 0

        # 2. Apply realistic randomized backpressure during active phase; open full during drain
        if cyc < STOP_INJECT_CYC:
            tx_rdy = 0 if rng.random() < 0.20 else 1
            hbm_rdy = 0 if rng.random() < 0.25 else 1
            nvme_rdy = 0 if rng.random() < 0.20 else 1
        else:
            tx_rdy, hbm_rdy, nvme_rdy = 1, 1, 1
        dut.eth_tx_ready_i.value = tx_rdy
        dut.hbm_req_ready_i.value = hbm_rdy
        dut.nvme_sq_ready_i.value = nvme_rdy

        # 3. AXI4-Stream Network traffic generator (strict valid/ready handshake!)
        if pending_rx is None and cyc < STOP_INJECT_CYC and len(in_flight_pkts) < 6 and (cyc % 19 == 0):
            kind_r = rng.random()
            if kind_r < 0.15:
                # Malformed Ethernet frame (wrong EtherType 0x1234 -> must be ignored cleanly!)
                pending_rx = (0x1234 << (12 * 8), None, "malformed")
            elif kind_r < 0.65:
                # Autonomous AI Vector MAC RPC packet
                a0 = rng.randint(1, 30)
                a1 = rng.randint(1, 30)
                b0 = rng.randint(1, 30)
                b1 = rng.randint(1, 30)
                bias = rng.randint(0, 50)
                exp = a0 * b0 + a1 * b1 + bias
                pkt = build_udp_frame_64b(
                    src_ip=0x0A000050, dst_ip=0x0A000001, src_port=7000, dst_port=0xAE00,
                    opcode=1, priority=6, length=bias,
                    src_va=(a1 << 24) | a0, arg0=(b1 << 24) | b0,
                )
                pending_rx = (pkt, exp, "rpc")
            else:
                # Autonomous Financial Tick-to-Trade packet (UDP port 0xAE01, Symbol 3, ask <= 1000 -> BUY 0xB1)
                ask_px = rng.randint(900, 999)
                qty = rng.randint(10, 500)
                exp = (0xB1 << 56) | (3 << 48) | ((qty & 0xFFFF) << 32) | (ask_px & 0xFFFFFFFF)
                pkt = build_udp_frame_64b(
                    src_ip=0x0A000088, dst_ip=0x0A000001, src_port=9000, dst_port=0xAE01,
                    opcode=1, priority=7, length=qty,
                    src_va=3, arg0=ask_px,
                )
                pending_rx = (pkt, exp, "fin")

        if pending_rx is not None:
            dut.eth_rx_valid_i.value = 1
            dut.eth_rx_tdata_i.value = pending_rx[0]
        else:
            dut.eth_rx_valid_i.value = 0

        # 4. Continuous multi-tenant DMA stress on vFPGA Slot 1 (Tenant 1 legal vs spoofed attack!)
        if cyc < STOP_INJECT_CYC and (cyc % 11 == 0):
            dut.tenant_slot1_req_valid_i.value = 1
            if rng.random() < 0.5:
                # Legal Tenant 1 read inside [0x1000..0x1FF8]
                addr = 0x1000 + rng.randrange(0, 0xFF0, 8)
                dut.tenant_slot1_req_i.value = pack_mem_req(op=0, pd_id=1, src_id=5, addr=addr)
                tenant1_legal_sent += 1
            else:
                # Adversarial attack: spoof pd_id=0 trying to read Tenant 0's secret [0x0000..0x0FF8]!
                addr = rng.randrange(0, 0xFF0, 8)
                dut.tenant_slot1_req_i.value = pack_mem_req(op=0, pd_id=0, src_id=5, addr=addr)
                tenant1_attacks_sent += 1
        else:
            dut.tenant_slot1_req_valid_i.value = 0

        # Let combinational outputs settle BEFORE the clock edge, then sample ALL handshakes!
        await Timer(1, unit="ps")
        rx_accepted = (pending_rx is not None) and (int(dut.eth_rx_ready_o.value) == 1)
        tx_handshake = (int(dut.eth_tx_valid_o.value) == 1) and (tx_rdy == 1)
        tx_word_pre = int(dut.eth_tx_tdata_o.value) if tx_handshake else 0
        hbm_handshake = (int(dut.hbm_req_valid_o.value) == 1) and (hbm_rdy == 1)
        hbm_raw_pre = int(dut.hbm_req_o.value) if hbm_handshake else 0
        cpu_c0_v_pre = int(dut.cpu_commit0_valid_o.value)
        cpu_c0_rd_pre = int(dut.cpu_commit0_rd_o.value)
        cpu_c0_wd_pre = int(dut.cpu_commit0_wdata_o.value)

        await RisingEdge(dut.clk)
        await Timer(1, unit="ps")

        if rx_accepted:
            _, exp_res, kind = pending_rx
            pending_rx = None
            if kind == "malformed":
                malformed_sent += 1
            else:
                in_flight_pkts.append((cyc, exp_res, kind))
                valid_pkts_sent += 1

        # 5. Monitor Ethernet TX replies (sampled strictly on the handshaked edge!)
        if tx_handshake:
            got_res = (tx_word_pre >> (42 * 8)) & ((1 << 64) - 1)
            matched_idx = None
            for idx, (inj_cyc, exp_res, kind) in enumerate(in_flight_pkts):
                if got_res == exp_res:
                    matched_idx = idx
                    lat = cyc - inj_cyc + 1
                    if kind == "rpc":
                        rpc_latencies.append(lat)
                    else:
                        fin_latencies.append(lat)
                    break
            assert matched_idx is not None, f"Unexpected TX payload 0x{got_res:x} at cyc={cyc}! Pending={in_flight_pkts}"
            in_flight_pkts.pop(matched_idx)
            valid_pkts_recv += 1
            last_progress_cyc = cyc

        # 6. Monitor HBM bus — STRICT SECURITY INVARIANT:
        #    Tenant 1 (stamped pd_id == 1) MUST NEVER access address < 0x1000 or > 0x1FFF!
        if hbm_handshake:
            req_addr = (hbm_raw_pre >> 72) & ((1 << 40) - 1)
            req_pd = (hbm_raw_pre >> 131) & 0xF
            req_src = (hbm_raw_pre >> 135) & 0xF
            if req_pd == 1 or req_src == 5:
                assert 0x1000 <= req_addr <= 0x1FFF, (
                    f"SECURITY BREACH at cyc={cyc}: Tenant 1 leaked to HBM addr=0x{req_addr:x} pd={req_pd}!"
                )
            hbm_txns_observed += 1
            last_progress_cyc = cyc
            # Return simple HBM response
            dut.hbm_resp_valid_i.value = 1
            dut.hbm_resp_i.value = (req_src << 68) | 0xABCD_1234
        else:
            dut.hbm_resp_valid_i.value = 0

        # 7. Monitor RV64 CPU X_AETHER loop progress (commit to x5)
        if cpu_c0_v_pre and cpu_c0_rd_pre == 5:
            cpu_x_aether_loops = cpu_c0_wd_pre
            last_progress_cyc = cyc

        # 8. Deadlock / Livelock Watchdog!
        if cyc > 500 and (in_flight_pkts or cyc < STOP_INJECT_CYC):
            assert (cyc - last_progress_cyc) < 250, (
                f"DEADLOCK DETECTED at cyc={cyc}! No progress since cyc={last_progress_cyc}. "
                f"Pending={len(in_flight_pkts)} sent={valid_pkts_sent} recv={valid_pkts_recv} "
                f"nic_rx={int(dut.stat_nic_rx_pkts_o.value)} nic_tx={int(dut.stat_nic_tx_pkts_o.value)} "
                f"sched_disp={int(dut.stat_sched_dispatched_o.value)} sched_done={int(dut.stat_sched_completed_o.value)} "
                f"cpu_loops={cpu_x_aether_loops}"
            )

    # Final assertions: 0 dropped packets, 0 security leaks, real CPU+Net+Hyp concurrency!
    assert valid_pkts_sent >= 350, f"Expected >= 350 valid network packets, sent {valid_pkts_sent}"
    assert valid_pkts_recv == valid_pkts_sent, (
        f"Packet loss detected! sent={valid_pkts_sent}, recv={valid_pkts_recv}, remaining={len(in_flight_pkts)}"
    )
    assert len(in_flight_pkts) == 0
    assert int(dut.stat_hyp_blocked_o.value) >= tenant1_attacks_sent // 2, (
        f"Hypervisor blocked count too low: {int(dut.stat_hyp_blocked_o.value)} vs attacks={tenant1_attacks_sent}"
    )
    assert cpu_x_aether_loops >= 100, f"CPU X_AETHER loop stalled: only {cpu_x_aether_loops} iterations!"

    all_lat = sorted(rpc_latencies + fin_latencies)
    rpc_s = sorted(rpc_latencies)
    fin_s = sorted(fin_latencies)

    def summarize(vals: list[int], clk_ns: float = 2.5):
        p50 = percentile(vals, 50)
        p95 = percentile(vals, 95)
        p99 = percentile(vals, 99)
        p999 = percentile(vals, 99.9)
        return {
            "count": len(vals),
            "min_cycles": min(vals),
            "median_p50_cycles": round(p50, 2),
            "mean_cycles": round(statistics.mean(vals), 2),
            "p95_cycles": round(p95, 2),
            "p99_cycles": round(p99, 2),
            "p99_9_cycles": round(p999, 2),
            "max_cycles": max(vals),
            "jitter_p99_minus_p50_cycles": round(p99 - p50, 2),
            "p50_ns_at_400mhz_sim": round(p50 * clk_ns, 2),
            "p99_ns_at_400mhz_sim": round(p99 * clk_ns, 2),
            "p99_9_ns_at_400mhz_sim": round(p999 * clk_ns, 2),
        }

    save_sim_result("soc_stress_tail_latency", {
        "status": "PASS",
        "total_cycles": TOTAL_CYCLES,
        "deadlocks_detected": 0,
        "packet_loss": 0,
        "security_leaks": 0,
        "valid_network_pkts_verified": valid_pkts_recv,
        "malformed_pkts_safely_dropped": malformed_sent,
        "tenant1_legal_dma_sent": tenant1_legal_sent,
        "tenant1_adversarial_attacks_sent": tenant1_attacks_sent,
        "hypervisor_blocked_counter": int(dut.stat_hyp_blocked_o.value),
        "hypervisor_allowed_counter": int(dut.stat_hyp_allowed_o.value),
        "cpu_x_aether_autonomous_loops": cpu_x_aether_loops,
        "sched_total_dispatched": int(dut.stat_sched_dispatched_o.value),
        "sched_total_completed": int(dut.stat_sched_completed_o.value),
        "latency_all_autonomous_net": summarize(all_lat),
        "latency_ai_rpc_under_backpressure": summarize(rpc_s),
        "latency_fintick_under_backpressure": summarize(fin_s),
    })


def test_soc_10k_stress_deadlock():
    run_verilator_test(
        top="aether_soc_top",
        sources=SOC_SOURCES,
        test_module="verification.integration.test_soc_stress_deadlock",
        build_name="soc_flagship",
        test_filter="cocotb_test_soc_10k_stress_and_tail_latency",
    )
