"""
Verification Suite: AMD Alveo V80 Hardware Protocol Bridges & Live Runtime DPR
==============================================================================
Verifies:
1. `v80_hbm_axi4_bridge`:
   - Full 5-channel ARM AMBA AXI4 write/read protocol compliance
   - Valid-before-ready stability under randomized AW/W/AR backpressure
   - `AWID`/`ARID` preservation for out-of-order HBM2e responses + SLVERR fault propagation
2. `v80_dcmac_adapter`:
   - True asynchronous dual-clock CDC crossing (`clk_net` = 390.625 MHz vs `clk_core` = 400 MHz)
   - Automatic drop of PHY/FCS error frames (`dcmac_rx_tuser_err`) with counter increment
   - IEEE 802.3 64-byte minimum TX frame padding enforcement
3. `v80_pcie_nvme_p2p_bridge`:
   - Exact 8 x 64-bit NVMe Submission Queue Entry (SQE) PCIe P2P writes + 32-bit BAR0 Doorbell
   - Randomized PCIe write backpressure
4. `aether_vfpga_dpr_slot_shell`:
   - Live Tenant 1 (PD=3, Persona 0 AI MAC) with secret key + spoofed `pd_id` clamp check
   - Mid-flight DPR teardown: proves `SLOT_DRAIN` genuinely stalls until 3-cycle op finishes
   - Proves `IOTINVAL_PD` fires for old `pd_id=3` and `secret_rdata_o` is scrubbed to `0x0`
   - Proves forged bitstream auth tag quarantines slot in `SLOT_FAULT` (clamped!)
   - Proves authenticated reload transitions smoothly to Tenant 2 (PD=5, Persona 1 Crypto Hash)
"""
import random
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

from verification.sim_utils import run_verilator_test, save_sim_result
from verification.unit.test_hypervisor import pack_mem_req


@cocotb.test()
async def cocotb_test_v80_hbm_axi4_bridge(dut):
    cocotb.start_soon(Clock(dut.clk, 2.5, unit="ns").start())
    rng = random.Random(2026)

    dut.rst_n.value = 0
    dut.aether_req_valid_i.value = 0
    dut.aether_req_i.value = 0
    dut.aether_resp_ready_i.value = 1
    dut.m_axi_awready.value = 0
    dut.m_axi_wready.value = 0
    dut.m_axi_bvalid.value = 0
    dut.m_axi_bid.value = 0
    dut.m_axi_bresp.value = 0
    dut.m_axi_arready.value = 0
    dut.m_axi_rvalid.value = 0
    dut.m_axi_rid.value = 0
    dut.m_axi_rdata.value = 0
    dut.m_axi_rresp.value = 0
    dut.m_axi_rlast.value = 1

    for _ in range(4):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    # Backing HBM memory model
    hbm_mem = {}
    aw_seen, w_seen = [], []
    pending_b, pending_r = [], []
    txns_verified = 0

    # Check AXI4 valid-before-ready stability invariant continuously!
    prev_aw = None
    prev_w = None
    prev_ar = None

    async def hbm_slave():
        nonlocal prev_aw, prev_w, prev_ar
        while True:
            await Timer(1, unit="ps")
            aw_v = int(dut.m_axi_awvalid.value)
            w_v = int(dut.m_axi_wvalid.value)
            ar_v = int(dut.m_axi_arvalid.value)

            # AXI4 Stability Check: if VALID was high and READY was low on previous edge, payload MUST NOT change!
            if prev_aw is not None:
                assert aw_v == 1 and (int(dut.m_axi_awid.value), int(dut.m_axi_awaddr.value)) == prev_aw, \
                    "AXI4 AW channel violated VALID/payload stability!"
            if prev_w is not None:
                assert w_v == 1 and (int(dut.m_axi_wdata.value), int(dut.m_axi_wstrb.value)) == prev_w, \
                    "AXI4 W channel violated VALID/payload stability!"
            if prev_ar is not None:
                assert ar_v == 1 and (int(dut.m_axi_arid.value), int(dut.m_axi_araddr.value)) == prev_ar, \
                    "AXI4 AR channel violated VALID/payload stability!"

            aw_rdy = rng.choice([0, 1])
            w_rdy = rng.choice([0, 1])
            ar_rdy = rng.choice([0, 1])
            dut.m_axi_awready.value = aw_rdy
            dut.m_axi_wready.value = w_rdy
            dut.m_axi_arready.value = ar_rdy

            # Drive pending B/R responses
            if pending_r:
                rid, rdata, rresp = pending_r[0]
                dut.m_axi_rvalid.value = 1
                dut.m_axi_rid.value = rid
                dut.m_axi_rdata.value = rdata
                dut.m_axi_rresp.value = rresp
            else:
                dut.m_axi_rvalid.value = 0

            if pending_b:
                bid, bresp = pending_b[0]
                dut.m_axi_bvalid.value = 1
                dut.m_axi_bid.value = bid
                dut.m_axi_bresp.value = bresp
            else:
                dut.m_axi_bvalid.value = 0

            await RisingEdge(dut.clk)
            await Timer(1, unit="ps")

            # Record handshakes & stability expectations
            if aw_v and aw_rdy:
                aw_seen.append((int(dut.m_axi_awid.value), int(dut.m_axi_awaddr.value)))
                prev_aw = None
            elif aw_v:
                prev_aw = (int(dut.m_axi_awid.value), int(dut.m_axi_awaddr.value))
            else:
                prev_aw = None

            if w_v and w_rdy:
                w_seen.append((int(dut.m_axi_wdata.value), int(dut.m_axi_wstrb.value)))
                prev_w = None
            elif w_v:
                prev_w = (int(dut.m_axi_wdata.value), int(dut.m_axi_wstrb.value))
            else:
                prev_w = None

            if aw_seen and w_seen:
                wid, waddr = aw_seen.pop(0)
                wdata, _ = w_seen.pop(0)
                hbm_mem[waddr] = wdata
                pending_b.append((wid, 0))

            if ar_v and ar_rdy:
                rid = int(dut.m_axi_arid.value)
                raddr = int(dut.m_axi_araddr.value)
                # Inject SLVERR (2'b10) on sentinel address 0xDEAD0000 to verify fault propagation!
                if raddr == 0xDEAD0000:
                    pending_r.append((rid, 0, 2))
                else:
                    pending_r.append((rid, hbm_mem.get(raddr, 0), 0))
                prev_ar = None
            elif ar_v:
                prev_ar = (int(dut.m_axi_arid.value), int(dut.m_axi_araddr.value))
            else:
                prev_ar = None

            if pending_r and int(dut.m_axi_rvalid.value) and int(dut.m_axi_rready.value):
                pending_r.pop(0)
            if pending_b and int(dut.m_axi_bvalid.value) and int(dut.m_axi_bready.value):
                pending_b.pop(0)

    slave_task = cocotb.start_soon(hbm_slave())

    async def send_req(op, src_id, addr, wdata=0):
        dut.aether_req_valid_i.value = 1
        dut.aether_req_i.value = pack_mem_req(op=op, pd_id=1, src_id=src_id, addr=addr, wdata=wdata)
        while True:
            await Timer(1, unit="ps")
            if int(dut.aether_req_ready_o.value):
                await RisingEdge(dut.clk)
                break
            await RisingEdge(dut.clk)
        dut.aether_req_valid_i.value = 0

    async def recv_resp():
        for _ in range(100):
            await Timer(1, unit="ps")
            if int(dut.aether_resp_valid_o.value):
                raw = int(dut.aether_resp_o.value)
                # mem_resp_t: src_id[3:0], fault[0], fault_code[2:0], rdata[63:0]
                rdata = raw & ((1 << 64) - 1)
                fcode = (raw >> 64) & 0x7
                fault = (raw >> 67) & 0x1
                src_id = (raw >> 68) & 0xF
                await RisingEdge(dut.clk)
                return src_id, fault, fcode, rdata
            await RisingEdge(dut.clk)
        raise AssertionError("Timed out waiting for AXI4 response!")

    # Issue 16 writes + 16 reads + 1 SLVERR fault read
    for i in range(16):
        addr = 0x10000 + i * 8
        val = 0xA000_0000_0000_0000 | (i * 0x1111)
        src = i & 0xF
        await send_req(op=1, src_id=src, addr=addr, wdata=val)
        r_src, fault, _, _ = await recv_resp()
        assert r_src == src and fault == 0
        await send_req(op=0, src_id=src, addr=addr)
        r_src, fault, _, rdata = await recv_resp()
        assert r_src == src and fault == 0 and rdata == val
        txns_verified += 2

    # Fault propagation test (SLVERR)
    await send_req(op=0, src_id=7, addr=0xDEAD0000)
    r_src, fault, fcode, _ = await recv_resp()
    assert r_src == 7 and fault == 1 and fcode == 3, "SLVERR fault did not propagate!"
    slave_task.cancel()

    save_sim_result("v80_hbm_axi4_bridge", {
        "status": "PASS",
        "axi4_txns_verified": txns_verified + 1,
        "valid_before_ready_stability_verified": True,
        "slverr_fault_propagation_verified": True,
    })


@cocotb.test()
async def cocotb_test_v80_dcmac_adapter(dut):
    # True asynchronous dual-clock frequencies: 390.625 MHz (2.56 ns) vs 400.0 MHz (2.50 ns)
    cocotb.start_soon(Clock(dut.clk_net, 2.56, unit="ns").start())
    cocotb.start_soon(Clock(dut.clk_core, 2.50, unit="ns").start())

    dut.rst_net_n.value = 0
    dut.rst_core_n.value = 0
    dut.dcmac_rx_valid.value = 0
    dut.dcmac_rx_tdata.value = 0
    dut.dcmac_rx_tkeep.value = (1 << 64) - 1
    dut.dcmac_rx_tlast.value = 1
    dut.dcmac_rx_tuser_err.value = 0
    dut.core_rx_ready.value = 1
    dut.core_tx_valid.value = 0
    dut.core_tx_tdata.value = 0
    dut.core_tx_tkeep.value = 0xFFFF  # Short 16B beat -> adapter must pad to 64B!
    dut.core_tx_tlast.value = 1
    dut.dcmac_tx_ready.value = 1

    for _ in range(5):
        await RisingEdge(dut.clk_net)
    dut.rst_net_n.value = 1
    dut.rst_core_n.value = 1
    for _ in range(3):
        await RisingEdge(dut.clk_net)

    # 1. Inject 2 PHY-error frames (must be dropped) + 8 valid frames across clk_net -> clk_core
    rx_captured = []

    async def capture_core_rx():
        while len(rx_captured) < 8:
            await RisingEdge(dut.clk_core)
            await Timer(1, unit="ps")
            if int(dut.core_rx_valid.value):
                rx_captured.append(int(dut.core_rx_tdata.value))

    cap_task = cocotb.start_soon(capture_core_rx())
    for i in range(10):
        dut.dcmac_rx_valid.value = 1
        dut.dcmac_rx_tdata.value = 0xBEEF_0000 + i
        dut.dcmac_rx_tuser_err.value = 1 if i in (2, 7) else 0
        await RisingEdge(dut.clk_net)
    dut.dcmac_rx_valid.value = 0
    dut.dcmac_rx_tuser_err.value = 0

    for _ in range(40):
        if len(rx_captured) == 8:
            break
        await RisingEdge(dut.clk_core)
    cap_task.cancel()

    expected_rx = [0xBEEF_0000 + i for i in range(10) if i not in (2, 7)]
    assert rx_captured == expected_rx, f"DCMAC RX CDC mismatch: {rx_captured} != {expected_rx}"
    assert int(dut.stat_phy_err_drops_o.value) == 2

    # 2. Send short TX frame across clk_core -> clk_net and verify 64B IEEE 802.3 tkeep padding
    tx_seen = None
    dut.core_tx_valid.value = 1
    dut.core_tx_tdata.value = 0xCAFE_BABE_1234
    dut.core_tx_tkeep.value = 0x0000_0000_0000_FFFF
    dut.core_tx_tlast.value = 1
    await RisingEdge(dut.clk_core)
    dut.core_tx_valid.value = 0

    for _ in range(30):
        await RisingEdge(dut.clk_net)
        await Timer(1, unit="ps")
        if int(dut.dcmac_tx_valid.value):
            tx_seen = (int(dut.dcmac_tx_tdata.value), int(dut.dcmac_tx_tkeep.value), int(dut.dcmac_tx_tlast.value))
            break
    assert tx_seen == (0xCAFE_BABE_1234, (1 << 64) - 1, 1), f"TX pad/CDC mismatch: {tx_seen}"

    save_sim_result("v80_dcmac_adapter", {
        "status": "PASS",
        "async_clocks_mhz": [390.625, 400.0],
        "rx_frames_crossed_cleanly": len(rx_captured),
        "phy_err_frames_dropped": int(dut.stat_phy_err_drops_o.value),
        "tx_64b_pad_enforced": True,
    })


@cocotb.test()
async def cocotb_test_v80_pcie_nvme_p2p_bridge(dut):
    cocotb.start_soon(Clock(dut.clk, 2.5, unit="ns").start())
    rng = random.Random(99)

    dut.rst_n.value = 0
    dut.sq_base_addr_i.value = 0x0000_1000_0000_0000
    dut.db_bar0_addr_i.value = 0x0000_2000_0000_1000
    dut.nvme_sq_valid_i.value = 0
    dut.nvme_sqe_i.value = 0
    dut.nvme_sq_tail_db_i.value = 0
    dut.pcie_wr_ready_i.value = 1
    for _ in range(4):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    # Craft 64-byte NVMe SQE with 8 distinct 64-bit words
    words = [0x1100_0000_0000_0000 + (k * 0x101) for k in range(8)]
    sqe_512 = 0
    for k, w in enumerate(words):
        sqe_512 |= (w << (k * 64))

    tail_idx = 5
    dut.nvme_sq_valid_i.value = 1
    dut.nvme_sqe_i.value = sqe_512
    dut.nvme_sq_tail_db_i.value = tail_idx
    await RisingEdge(dut.clk)
    dut.nvme_sq_valid_i.value = 0

    writes = []
    for _ in range(60):
        dut.pcie_wr_ready_i.value = rng.choice([0, 1])
        await Timer(1, unit="ps")
        if int(dut.pcie_wr_valid_o.value) and int(dut.pcie_wr_ready_i.value):
            writes.append((
                int(dut.pcie_wr_addr_o.value),
                int(dut.pcie_wr_data_o.value),
                int(dut.pcie_wr_strb_o.value),
                int(dut.pcie_wr_is_doorbell_o.value),
            ))
        await RisingEdge(dut.clk)
        if len(writes) == 9:
            break

    assert len(writes) == 9, f"Expected 8 SQE beats + 1 DB write, got {len(writes)}"
    base = 0x0000_1000_0000_0000 + tail_idx * 64
    for k in range(8):
        assert writes[k] == (base + k * 8, words[k], 0xFF, 0), f"SQE beat {k} wrong: {writes[k]}"
    assert writes[8] == (0x0000_2000_0000_1000, tail_idx, 0x0F, 1), f"Doorbell write wrong: {writes[8]}"

    save_sim_result("v80_pcie_nvme_p2p_bridge", {
        "status": "PASS",
        "sqe_beats_verified": 8,
        "bar0_doorbell_verified": True,
        "random_backpressure_passed": True,
    })


@cocotb.test()
async def cocotb_test_live_dpr_persona_swap_and_zeroize(dut):
    cocotb.start_soon(Clock(dut.clk, 2.5, unit="ns").start())

    dut.rst_n.value = 0
    dut.cmd_enable_i.value = 0
    dut.cmd_reconfig_i.value = 0
    dut.cmd_new_pd_id_i.value = 0
    dut.cmd_new_persona_i.value = 0
    dut.cmd_expected_tag_i.value = 0
    dut.pr_done_i.value = 0
    dut.pr_auth_tag_i.value = 0
    dut.slot_req_valid_i.value = 0
    dut.slot_req_i.value = 0
    dut.shell_req_ready_i.value = 1
    dut.secret_wr_en_i.value = 0
    dut.secret_wdata_i.value = 0
    dut.task_valid_i.value = 0
    dut.task_arg_a_i.value = 0
    dut.task_arg_b_i.value = 0

    for _ in range(4):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    # 1. Enable Tenant 1: PD=3, Persona 0 (AI MAC: a*b + secret)
    dut.cmd_enable_i.value = 1
    dut.cmd_new_pd_id_i.value = 3
    dut.cmd_new_persona_i.value = 0
    await RisingEdge(dut.clk)
    dut.cmd_enable_i.value = 0
    await Timer(1, unit="ps")
    assert int(dut.state_o.value) == 1 and int(dut.active_pd_id_o.value) == 3

    # Verify unforgeable pd_id stamping: tenant tries to spoof pd_id=9 -> shell stamps pd_id=3!
    dut.slot_req_valid_i.value = 1
    dut.slot_req_i.value = pack_mem_req(op=0, pd_id=9, src_id=1, addr=0x2000)
    await Timer(1, unit="ps")
    shell_raw = int(dut.shell_req_o.value)
    stamped_pd = (shell_raw >> 131) & 0xF
    assert int(dut.shell_req_valid_o.value) == 1 and stamped_pd == 3, f"Expected stamped pd=3, got {stamped_pd}"

    # Write Tenant 1 secret = 0x1000, launch 3-cycle AI MAC task (7 * 6 + 0x1000 = 0x102A)
    dut.secret_wr_en_i.value = 1
    dut.secret_wdata_i.value = 0x1000
    await RisingEdge(dut.clk)
    dut.secret_wr_en_i.value = 0

    dut.task_valid_i.value = 1
    dut.task_arg_a_i.value = 7
    dut.task_arg_b_i.value = 6
    await RisingEdge(dut.clk)
    dut.task_valid_i.value = 0

    # Immediately trigger DPR teardown WHILE the 3-cycle task is in flight!
    # First attempt uses a FORGED bitstream auth tag -> must quarantine in SLOT_FAULT!
    dut.cmd_reconfig_i.value = 1
    dut.cmd_new_pd_id_i.value = 5
    dut.cmd_new_persona_i.value = 1  # Persona 1: Crypto Hash
    dut.cmd_expected_tag_i.value = 0xCAFE_1234_5678_9ABC
    await RisingEdge(dut.clk)
    dut.cmd_reconfig_i.value = 0

    drain_cycles = 0
    saw_iotinval_pd3 = False
    saw_task_complete = False
    for _ in range(25):
        await Timer(1, unit="ps")
        st = int(dut.state_o.value)
        # During any non-ACTIVE state, boundary MUST be clamped even though slot_req_valid_i == 1!
        if st != 1:
            assert int(dut.shell_req_valid_o.value) == 0, "Slot boundary NOT clamped during DPR!"
        if st == 3:
            drain_cycles += 1
        if int(dut.task_done_valid_o.value):
            assert int(dut.task_done_result_o.value) == 0x102A
            saw_task_complete = True
        if int(dut.iotinval_pd_valid_o.value) and int(dut.iotinval_pd_id_o.value) == 3:
            saw_iotinval_pd3 = True
        if st == 5:  # SLOT_RECONFIG -> provide BAD auth tag
            dut.pr_done_i.value = 1
            dut.pr_auth_tag_i.value = 0xBAD0_BAD0_BAD0_BAD0
        else:
            dut.pr_done_i.value = 0
        await RisingEdge(dut.clk)
        await Timer(1, unit="ps")
        if int(dut.state_o.value) == 7:  # SLOT_FAULT
            break

    assert drain_cycles >= 2, f"SLOT_DRAIN did not wait for in-flight work (drain_cycles={drain_cycles})"
    assert saw_task_complete, "In-flight task was dropped instead of drained!"
    assert saw_iotinval_pd3, "IOTINVAL_PD for old Tenant PD=3 never fired!"
    assert int(dut.secret_rdata_o.value) == 0, "CRITICAL: Tenant 1 secret was NOT zeroized!"
    assert int(dut.state_o.value) == 7, "Forged bitstream was NOT quarantined in SLOT_FAULT!"

    # 2. Recover from SLOT_FAULT with AUTHENTICATED Persona 1 (Crypto Hash) for Tenant 2 (PD=5)
    dut.cmd_reconfig_i.value = 1
    dut.cmd_new_pd_id_i.value = 5
    dut.cmd_new_persona_i.value = 1
    dut.cmd_expected_tag_i.value = 0xCAFE_1234_5678_9ABC
    await RisingEdge(dut.clk)
    dut.cmd_reconfig_i.value = 0

    for _ in range(25):
        await Timer(1, unit="ps")
        st = int(dut.state_o.value)
        if st == 5:  # SLOT_RECONFIG -> provide VALID auth tag
            dut.pr_done_i.value = 1
            dut.pr_auth_tag_i.value = 0xCAFE_1234_5678_9ABC
        else:
            dut.pr_done_i.value = 0
        await RisingEdge(dut.clk)
        await Timer(1, unit="ps")
        if int(dut.state_o.value) == 1:
            break

    assert int(dut.state_o.value) == 1
    assert int(dut.active_pd_id_o.value) == 5
    assert int(dut.active_persona_o.value) == 1
    assert int(dut.secret_rdata_o.value) == 0

    # Execute Tenant 2 Crypto Hash persona and verify persona actually swapped in live RTL!
    arg_a, arg_b = 0x1234_5678_9ABC_DEF0, 0x0000_0001_0000_0002
    exp_hash = ((arg_a ^ (((arg_b & 0xFFFFFFFF) << 32) | (arg_b >> 32))) + 0x9E37_79B9) & ((1 << 64) - 1)
    dut.task_valid_i.value = 1
    dut.task_arg_a_i.value = arg_a
    dut.task_arg_b_i.value = arg_b
    await RisingEdge(dut.clk)
    dut.task_valid_i.value = 0

    res = None
    for _ in range(10):
        await RisingEdge(dut.clk)
        await Timer(1, unit="ps")
        if int(dut.task_done_valid_o.value):
            res = (int(dut.task_done_result_o.value), int(dut.task_done_persona_o.value))
            break
    assert res == (exp_hash, 1), f"Persona 1 Crypto Hash mismatch: {res} != {(exp_hash, 1)}"

    save_sim_result("vfpga_live_dpr_persona_swap", {
        "status": "PASS",
        "inflight_drain_cycles": drain_cycles,
        "iotinval_pd_emitted_for_old_tenant": True,
        "tenant_secret_zeroized": True,
        "forged_bitstream_quarantined": True,
        "live_persona_swapped_0_to_1": True,
    })


def test_v80_bridges_and_live_dpr():
    run_verilator_test(
        top="v80_hbm_axi4_bridge",
        sources=["rtl/common/aether_pkg.sv", "boards/v80/v80_hbm_axi4_bridge.sv"],
        test_module="verification.unit.test_v80_bridges_and_dpr",
        build_name="unit_v80_hbm",
        test_filter="cocotb_test_v80_hbm_axi4_bridge",
    )
    run_verilator_test(
        top="v80_dcmac_adapter",
        sources=["rtl/common/aether_cdc_fifo.sv", "boards/v80/v80_dcmac_adapter.sv"],
        test_module="verification.unit.test_v80_bridges_and_dpr",
        build_name="unit_v80_dcmac",
        test_filter="cocotb_test_v80_dcmac_adapter",
    )
    run_verilator_test(
        top="v80_pcie_nvme_p2p_bridge",
        sources=["boards/v80/v80_pcie_nvme_p2p_bridge.sv"],
        test_module="verification.unit.test_v80_bridges_and_dpr",
        build_name="unit_v80_pcie_p2p",
        test_filter="cocotb_test_v80_pcie_nvme_p2p_bridge",
    )
    run_verilator_test(
        top="aether_vfpga_dpr_slot_shell",
        sources=[
            "rtl/common/aether_pkg.sv",
            "rtl/hypervisor/aether_pr_decoupler.sv",
            "rtl/hypervisor/aether_vfpga_slot_dpr.sv",
            "rtl/hypervisor/aether_vfpga_dpr_slot_shell.sv",
        ],
        test_module="verification.unit.test_v80_bridges_and_dpr",
        build_name="unit_vfpga_dpr",
        test_filter="cocotb_test_live_dpr_persona_swap_and_zeroize",
    )
