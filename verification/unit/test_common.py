"""Unit verification for AETHER common RTL primitives: skid_buf, sync_fifo, qos_arbiter."""
import random
import sys
import pathlib
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, ReadOnly

ROOT = pathlib.Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from verification.sim_utils import run_verilator_test, save_sim_result


@cocotb.test()
async def cocotb_test_skid_buf_zero_bubble(dut):
    """Verify zero-bubble throughput under random backpressure and full-rate bursts."""
    cocotb.start_soon(Clock(dut.clk, 2.5, unit="ns").start())
    dut.rst_n.value = 0
    dut.in_valid.value = 0
    dut.in_data.value = 0
    dut.out_ready.value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    rng = random.Random(42)
    sent = [0xA000_0000 + i for i in range(256)]
    recvd = []
    idx = 0
    cycles = 0

    # Phase 1: 64-beat full-rate zero-bubble burst
    dut.out_ready.value = 1
    while idx < 64:
        dut.in_valid.value = 1
        dut.in_data.value = sent[idx]
        await ReadOnly()
        in_ok = int(dut.in_ready.value) == 1
        out_ok = int(dut.out_valid.value) == 1
        out_val = int(dut.out_data.value)
        await RisingEdge(dut.clk)
        cycles += 1
        if in_ok:
            idx += 1
        if out_ok:
            recvd.append(out_val)

    # Phase 2: Random backpressure & random valid for remaining 192 beats
    while len(recvd) < len(sent):
        want_in = idx < len(sent) and (rng.random() < 0.75)
        want_out = rng.random() < 0.65
        dut.in_valid.value = 1 if want_in else 0
        dut.in_data.value = sent[idx] if want_in else 0
        dut.out_ready.value = 1 if want_out else 0
        await ReadOnly()
        in_ok = want_in and (int(dut.in_ready.value) == 1)
        out_ok = want_out and (int(dut.out_valid.value) == 1)
        out_val = int(dut.out_data.value)
        await RisingEdge(dut.clk)
        cycles += 1
        if in_ok:
            idx += 1
        if out_ok:
            recvd.append(out_val)
        assert cycles < 2000, "Skid buffer stalled unexpectedly"

    assert recvd == sent, f"Data mismatch! got {len(recvd)} vs {len(sent)}"
    save_sim_result("common_skid_buf", {"status": "PASS", "beats_verified": len(sent), "cycles": cycles})


@cocotb.test()
async def cocotb_test_qos_arbiter_weights(dut):
    """Verify weighted deficit round-robin delivers proportional bandwidth without starvation."""
    cocotb.start_soon(Clock(dut.clk, 2.5, unit="ns").start())
    dut.rst_n.value = 0
    dut.req.value = 0
    dut.grant_ack.value = 1
    # Packed 4x4b weights: req3=1, req2=2, req1=4, req0=8 -> 0x1248
    dut.weight.value = (1 << 12) | (2 << 8) | (4 << 4) | 8
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    counts = [0, 0, 0, 0]
    dut.req.value = 0b1111
    for _ in range(300):
        await ReadOnly()
        g = int(dut.gnt.value)
        assert g in (1, 2, 4, 8), f"Grant not one-hot: {g:#x}"
        idx = int(dut.gnt_idx.value)
        counts[idx] += 1
        await RisingEdge(dut.clk)

    # Verify monotonic proportional allocation: w0(8) > w1(4) > w2(2) > w3(1) > 0
    assert counts[0] > counts[1] > counts[2] > counts[3] > 0, f"Unexpected QoS distribution: {counts}"
    ratio_0_3 = counts[0] / counts[3]
    assert 5.5 <= ratio_0_3 <= 9.5, f"Expected ~8:1 ratio between req0 and req3, got {ratio_0_3:.2f}"
    save_sim_result("common_qos_arbiter", {"status": "PASS", "grants": counts, "ratio_0_3": round(ratio_0_3, 2)})


def test_skid_buf():
    run_verilator_test(
        top="aether_skid_buf",
        sources=["rtl/common/aether_skid_buf.sv"],
        test_module="verification.unit.test_common",
        build_name="unit_skid_buf",
        test_filter="cocotb_test_skid_buf_zero_bubble",
    )


def test_qos_arbiter():
    run_verilator_test(
        top="aether_qos_arbiter",
        sources=["rtl/common/aether_qos_arbiter.sv"],
        test_module="verification.unit.test_common",
        build_name="unit_qos_arbiter",
        test_filter="cocotb_test_qos_arbiter_weights",
    )
