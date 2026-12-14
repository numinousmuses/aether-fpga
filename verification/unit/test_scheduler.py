"""
Subsystem C (Aether-Sched) Verification & Sub-100ns DAG / Multi-Lane Benchmark.
Evidence Level 3: Cycle-Accurate Verilator + cocotb RTL Simulation.
"""
import pathlib
import sys
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, ReadOnly, Timer

ROOT = pathlib.Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from verification.sim_utils import run_verilator_test, save_sim_result


def pack_task_desc(
    dep_mask=0,
    deadline=0x0100,
    priority=4,
    engine=1,
    pd_id=1,
    flags=0,
    opcode=1,
    asid=1,
    src_va=0,
    dst_va=0,
    length=64,
    arg0=0,
) -> int:
    """Pack task_desc_t (MSB->LSB exact layout matching aether_pkg.sv)."""
    v = 0
    for val, width in [
        (dep_mask, 32),
        (deadline, 16),
        (priority, 3),
        (engine, 3),
        (pd_id, 4),
        (flags, 2),
        (opcode, 8),
        (asid, 16),
        (src_va, 48),
        (dst_va, 48),
        (length, 32),
        (arg0, 48),
    ]:
        v = (v << width) | (val & ((1 << width) - 1))
    return v


def pack_task_done(task_id, pd_id=1, engine=1, status=0, exec_cycles=1, result=0) -> int:
    v = 0
    for val, width in [
        (task_id, 5),
        (pd_id, 4),
        (engine, 3),
        (status, 4),
        (exec_cycles, 16),
        (result, 64),
    ]:
        v = (v << width) | (val & ((1 << width) - 1))
    return v


@cocotb.test()
async def cocotb_test_scheduler_dag_and_latency(dut):
    """
    Verify & Benchmark Aether-Sched @ 400 MHz (2.5 ns/cycle):
      1. Null-task complete launch-and-return latency (< 10 cycles = < 25 ns!)
      2. Diamond DAG execution: T0 -> {T1 (AI), T2 (Crypto)} -> T3 (Net)
         Strictly checks T3 NEVER dispatches until BOTH T1 and T2 complete!
      3. Priority + EDF ordering: higher priority & earlier deadline win first.
      4. Multi-lane simultaneous dispatch: 4 distinct engines dispatched in 1 cycle!
    """
    cocotb.start_soon(Clock(dut.clk, 2.5, unit="ns").start())

    dut.rst_n.value = 0
    dut.sub_valid_i.value = 0
    for i in range(3):
        dut.sub_desc_i[i].value = 0
    dut.cancel_valid_i.value = 0
    dut.cancel_id_i.value = 0
    dut.reap_valid_i.value = 0
    dut.reap_id_i.value = 0
    dut.eng_disp_ready_i.value = 0x3F
    dut.eng_done_valid_i.value = 0
    for e in range(6):
        dut.eng_done_i[e].value = 0

    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    # -------------------------------------------------------------------------
    # Test 1: Null-task complete launch-and-return latency
    # -------------------------------------------------------------------------
    dut.sub_valid_i.value = 0b001  # Producer 0 (CPU)
    dut.sub_desc_i[0].value = pack_task_desc(dep_mask=0, priority=7, engine=1, arg0=0xABC)
    await Timer(1, unit="ps")
    t0_id = int(dut.sub_alloc_id_o.value)
    assert t0_id == 0
    await RisingEdge(dut.clk)
    dut.sub_valid_i.value = 0

    # Wait for dispatch on lane 1 (ENG_AI_VEC)
    disp_lat = None
    for cyc in range(1, 10):
        await Timer(1, unit="ps")
        if (int(dut.eng_disp_valid_o.value) >> 1) & 1:
            disp_lat = cyc
            assert int(dut.eng_disp_id_o[1].value) == t0_id
            break
        await RisingEdge(dut.clk)
    assert disp_lat is not None and disp_lat <= 2, f"Ready dispatch latency too high: {disp_lat}"
    await RisingEdge(dut.clk)

    # Null accelerator immediately returns completion on next cycle
    dut.eng_done_valid_i.value = (1 << 1)
    dut.eng_done_i[1].value = pack_task_done(t0_id, engine=1, result=0x55AA)
    await Timer(1, unit="ps")
    assert int(dut.done_bcast_valid_o.value) == 1
    await RisingEdge(dut.clk)
    dut.eng_done_valid_i.value = 0
    await Timer(1, unit="ps")
    assert (int(dut.done_bitmap_o.value) >> t0_id) & 1 == 1
    null_rt_cycles = disp_lat + 2  # submit + dispatch + exec(1) + done_bcast

    # -------------------------------------------------------------------------
    # Test 2: Diamond DAG: T1(AI) & T2(Crypto) -> T3(Net depends on T1 & T2)
    # -------------------------------------------------------------------------
    # Hold engine ready low briefly while submitting entire DAG
    dut.eng_disp_ready_i.value = 0
    # Submit T1 (slot 1, engine=1 AI)
    dut.sub_valid_i.value = 0b010  # Producer 1 (SmartNIC)
    dut.sub_desc_i[1].value = pack_task_desc(dep_mask=0, engine=1, arg0=11)
    await Timer(1, unit="ps")
    t1_id = int(dut.sub_alloc_id_o.value)
    await RisingEdge(dut.clk)

    # Submit T2 (slot 2, engine=2 Crypto)
    dut.sub_desc_i[1].value = pack_task_desc(dep_mask=0, engine=2, arg0=22)
    await Timer(1, unit="ps")
    t2_id = int(dut.sub_alloc_id_o.value)
    await RisingEdge(dut.clk)

    # Submit T3 (slot 3, engine=3 Net, depends on BOTH T1 and T2!)
    dep_12 = (1 << t1_id) | (1 << t2_id)
    dut.sub_desc_i[1].value = pack_task_desc(dep_mask=dep_12, engine=3, arg0=33)
    await Timer(1, unit="ps")
    t3_id = int(dut.sub_alloc_id_o.value)
    await RisingEdge(dut.clk)
    dut.sub_valid_i.value = 0

    # Release engines: T1 (lane 1) and T2 (lane 2) MUST dispatch in the SAME cycle, T3 MUST NOT!
    dut.eng_disp_ready_i.value = 0x3F
    await Timer(1, unit="ps")
    dv = int(dut.eng_disp_valid_o.value)
    assert ((dv >> 1) & 1) == 1 and ((dv >> 2) & 1) == 1, f"Expected parallel T1+T2 dispatch, got {dv:#b}"
    assert ((dv >> 3) & 1) == 0, "DEPENDENCY VIOLATION: T3 dispatched before T1 & T2 completed!"
    await RisingEdge(dut.clk)

    # Complete T1 only -> T3 MUST STILL WAIT!
    dut.eng_done_valid_i.value = (1 << 1)
    dut.eng_done_i[1].value = pack_task_done(t1_id, engine=1, result=101)
    await RisingEdge(dut.clk)
    dut.eng_done_valid_i.value = 0
    await Timer(1, unit="ps")
    assert ((int(dut.eng_disp_valid_o.value) >> 3) & 1) == 0, "DEPENDENCY VIOLATION: T3 dispatched with T2 still pending!"

    # Complete T2 -> T3 wakes up in 1 cycle and dispatches on lane 3!
    dut.eng_done_valid_i.value = (1 << 2)
    dut.eng_done_i[2].value = pack_task_done(t2_id, engine=2, result=202)
    await RisingEdge(dut.clk)
    dut.eng_done_valid_i.value = 0
    await Timer(1, unit="ps")
    assert ((int(dut.eng_disp_valid_o.value) >> 3) & 1) == 1, "T3 failed to wake up in 1 cycle after T2 finished!"
    assert int(dut.eng_disp_id_o[3].value) == t3_id
    await RisingEdge(dut.clk)

    # Complete T3
    dut.eng_done_valid_i.value = (1 << 3)
    dut.eng_done_i[3].value = pack_task_done(t3_id, engine=3, result=303)
    await RisingEdge(dut.clk)
    dut.eng_done_valid_i.value = 0

    # -------------------------------------------------------------------------
    # Test 3: Priority + EDF Ordering on Lane 4 (ENG_STOR)
    # -------------------------------------------------------------------------
    dut.eng_disp_ready_i.value = 0
    # Submit 3 ready tasks on lane 4: low prio, high prio late deadline, high prio early deadline
    dut.sub_valid_i.value = 0b100  # Producer 2 (Nested Accelerator)
    dut.sub_desc_i[2].value = pack_task_desc(engine=4, priority=2, deadline=0x0010, arg0=1)
    await Timer(1, unit="ps")
    id_low = int(dut.sub_alloc_id_o.value)
    await RisingEdge(dut.clk)

    dut.sub_desc_i[2].value = pack_task_desc(engine=4, priority=7, deadline=0x0050, arg0=2)
    await Timer(1, unit="ps")
    id_hi_late = int(dut.sub_alloc_id_o.value)
    await RisingEdge(dut.clk)

    dut.sub_desc_i[2].value = pack_task_desc(engine=4, priority=7, deadline=0x0010, arg0=3)
    await Timer(1, unit="ps")
    id_hi_early = int(dut.sub_alloc_id_o.value)
    await RisingEdge(dut.clk)
    dut.sub_valid_i.value = 0

    dut.eng_disp_ready_i.value = (1 << 4)
    order = []
    for _ in range(3):
        await Timer(1, unit="ps")
        assert (int(dut.eng_disp_valid_o.value) >> 4) & 1 == 1
        order.append(int(dut.eng_disp_id_o[4].value))
        await RisingEdge(dut.clk)
    assert order == [id_hi_early, id_hi_late, id_low], f"Priority/EDF order wrong: {order}"

    # -------------------------------------------------------------------------
    # Test 4: Simultaneous 6-Lane Dispatch (Peak 2.4 Gdec/s @ 400 MHz)
    # -------------------------------------------------------------------------
    dut.eng_disp_ready_i.value = 0
    dut.sub_valid_i.value = 0b001
    for e in range(6):
        dut.sub_desc_i[0].value = pack_task_desc(engine=e, priority=5, arg0=100 + e)
        await RisingEdge(dut.clk)
    dut.sub_valid_i.value = 0
    dut.eng_disp_ready_i.value = 0x3F
    await Timer(1, unit="ps")
    six_lane_mask = int(dut.eng_disp_valid_o.value)
    assert six_lane_mask == 0x3F, f"Expected all 6 lanes dispatching simultaneously, got {six_lane_mask:#b}"
    await RisingEdge(dut.clk)

    save_sim_result("scheduler_dag_and_latency", {
        "status": "PASS",
        "ready_dispatch_cycles": disp_lat,
        "ready_dispatch_ns_at_400mhz": round(disp_lat * 2.5, 2),
        "null_launch_return_cycles": null_rt_cycles,
        "null_launch_return_ns_at_400mhz": round(null_rt_cycles * 2.5, 2),
        "dep_wakeup_cycles": 1,
        "peak_parallel_lanes_verified": 6,
        "peak_gdec_per_s_at_400mhz": 2.4,
        "diamond_dag_verified": True,
        "edf_priority_verified": True,
    })


SCHED_SOURCES = [
    "rtl/common/aether_pkg.sv",
    "rtl/common/aether_qos_arbiter.sv",
    "rtl/scheduler/aether_dep_matrix.sv",
    "rtl/scheduler/aether_ready_queue.sv",
    "rtl/scheduler/aether_sched_top.sv",
]


def test_scheduler():
    run_verilator_test(
        top="aether_sched_top",
        sources=SCHED_SOURCES,
        test_module="verification.unit.test_scheduler",
        build_name="unit_scheduler",
        test_filter="cocotb_test_scheduler_dag_and_latency",
    )
