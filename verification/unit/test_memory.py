"""
Subsystem F (Aether-MMU) Verification & Multi-Lane Sv39 Translation Benchmark.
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


def pack_mem_req(src_id=0, pd_id=1, asid=1, op=0, use_va=1, addr=0, wdata=0, wstrb=0xFF) -> int:
    v = 0
    for val, w in [
        (src_id, 4),
        (pd_id, 4),
        (asid, 16),
        (op, 2),
        (use_va, 1),
        (addr, 40),
        (wdata, 64),
        (wstrb, 8),
    ]:
        v = (v << w) | (val & ((1 << w) - 1))
    return v


def make_pte(ppn: int, v=1, r=0, w=0, x=0, u=1, g=0, a=1, d=1) -> int:
    return ((ppn & ((1 << 28) - 1)) << 10) | (d << 7) | (a << 6) | (g << 5) | (u << 4) | (x << 3) | (w << 2) | (r << 1) | v


@cocotb.test()
async def cocotb_test_mmu_sv39_ptw_hugepage_and_inval(dut):
    """
    Verify & Benchmark Aether-MMU @ 400 MHz:
      1. Build real 3-level Sv39 page table in simulated physical RAM:
         - 4 KiB R/W page: VA 0x0000_0040_1234 -> PA 0x0000_0090_1234 (pd=1, asid=1)
         - 2 MiB Read-Only megapage: VA 0x0000_0020_5678 -> PA 0x0000_00A0_5678
      2. Cold miss triggers autonomous 3-level Sv39 Hardware PTW (measure exact walk cycles!)
      3. Warm hit across ALL 4 LANES SIMULTANEOUSLY (4 translations in 1 cycle = 1.6 Gtrans/s @ 400 MHz!)
      4. Write to Read-Only 2 MiB megapage triggers immediate 1-cycle permission fault!
      5. Cross-tenant isolation: pd=2 CANNOT hit pd=1's cached TLB entry!
      6. IOTINVAL_PD(pd=1) purges all pd=1 mappings in 1 cycle (subsequent lookup misses cleanly!).
    """
    cocotb.start_soon(Clock(dut.clk, 2.5, unit="ns").start())

    dut.rst_n.value = 0
    dut.pt_cfg_we_i.value = 0
    dut.pt_cfg_pd_id_i.value = 0
    dut.pt_cfg_root_ppn_i.value = 0
    dut.lane_weights_i.value = (2 << 12) | (2 << 8) | (2 << 4) | 2
    dut.inval_valid_i.value = 0
    dut.inval_mode_i.value = 0
    dut.inval_pd_id_i.value = 0
    dut.inval_asid_i.value = 0
    dut.inval_vpn_i.value = 0
    dut.lane_req_valid_i.value = 0
    for l in range(4):
        dut.lane_req_i[l].value = 0
    dut.ptw_mem_req_ready_i.value = 1
    dut.ptw_mem_resp_valid_i.value = 0
    dut.ptw_mem_resp_data_i.value = 0
    dut.phys_mem_ready_i.value = 1

    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    # Construct real Sv39 Page Table in physical memory:
    # Root L2 table at PPN 0x10 (PA 0x10000)
    # L1 table at PPN 0x11 (PA 0x11000)
    # L0 table at PPN 0x12 (PA 0x12000)
    pt_mem = {}
    root_ppn = 0x10
    l1_ppn = 0x11
    l0_ppn = 0x12

    # VA1 = 0x0040_1234 -> VPN2=0, VPN1=2, VPN0=1, off=0x234 -> 4KB R/W at PPN=0x901
    va1 = 0x0040_1234
    pa1_exp = 0x0090_1234
    pt_mem[(root_ppn << 12) | (0 << 3)] = make_pte(l1_ppn, r=0, w=0, x=0)  # L2 pointer
    pt_mem[(l1_ppn << 12) | (2 << 3)] = make_pte(l0_ppn, r=0, w=0, x=0)    # L1 pointer
    pt_mem[(l0_ppn << 12) | (1 << 3)] = make_pte(0x901, r=1, w=1, x=0)     # L0 4KB leaf R/W

    # VA2 = 0x0020_5678 -> VPN2=0, VPN1=1 -> 2 MiB READ-ONLY Megapage at PPN=0xA00 (2MB aligned!)
    va2 = 0x0020_5678
    pa2_exp = 0x00A0_5678
    pt_mem[(l1_ppn << 12) | (1 << 3)] = make_pte(0xA00, r=1, w=0, x=0)     # L1 2MB leaf R-only!

    # Configure Tenant 1 root PPN
    dut.pt_cfg_we_i.value = 1
    dut.pt_cfg_pd_id_i.value = 1
    dut.pt_cfg_root_ppn_i.value = root_ppn
    await RisingEdge(dut.clk)
    dut.pt_cfg_we_i.value = 0
    await RisingEdge(dut.clk)

    async def service_ptw_step():
        """1-cycle physical memory responder for Hardware PTW."""
        await Timer(1, unit="ps")
        if int(dut.ptw_mem_req_valid_o.value) == 1:
            paddr = int(dut.ptw_mem_req_addr_o.value)
            pte = pt_mem.get(paddr, 0)
            await RisingEdge(dut.clk)
            dut.ptw_mem_resp_valid_i.value = 1
            dut.ptw_mem_resp_data_i.value = pte
            await RisingEdge(dut.clk)
            dut.ptw_mem_resp_valid_i.value = 0
            return 2
        else:
            await RisingEdge(dut.clk)
            return 1

    # 1. Cold TLB Miss on VA1 (4 KiB page) -> Autonomous 3-level Sv39 PTW
    dut.lane_req_valid_i.value = 0b0001
    dut.lane_req_i[0].value = pack_mem_req(src_id=0, pd_id=1, asid=1, op=1, use_va=1, addr=va1)
    ptw_cycles_4k = 0
    for _ in range(30):
        await Timer(1, unit="ps")
        if int(dut.lane_tr_valid_o.value) & 1:
            assert int(dut.lane_tr_pa_o[0].value) == pa1_exp, f"Bad 4K PA: {int(dut.lane_tr_pa_o[0].value):#x}"
            break
        ptw_cycles_4k += await service_ptw_step()
    assert int(dut.lane_tr_valid_o.value) & 1, "PTW failed to resolve 4KB VA1!"
    dut.lane_req_valid_i.value = 0
    await RisingEdge(dut.clk)

    # 2. Cold TLB Miss on VA2 (2 MiB Megapage, Read) -> Faster 2-level Sv39 PTW!
    dut.lane_req_valid_i.value = 0b0010
    dut.lane_req_i[1].value = pack_mem_req(src_id=1, pd_id=1, asid=1, op=0, use_va=1, addr=va2)
    ptw_cycles_2m = 0
    for _ in range(30):
        await Timer(1, unit="ps")
        if (int(dut.lane_tr_valid_o.value) >> 1) & 1:
            assert int(dut.lane_tr_pa_o[1].value) == pa2_exp, f"Bad 2M PA: {int(dut.lane_tr_pa_o[1].value):#x}"
            break
        ptw_cycles_2m += await service_ptw_step()
    assert (int(dut.lane_tr_valid_o.value) >> 1) & 1, "PTW failed to resolve 2MB Megapage VA2!"
    assert ptw_cycles_2m < ptw_cycles_4k, "Expected 2MB megapage walk to be faster than 4KB 3-level walk!"
    dut.lane_req_valid_i.value = 0
    await RisingEdge(dut.clk)

    # 3. Simultaneous 4-Lane Warm TLB Hit (4 translations in 1 cycle = 1.6 Gtrans/s @ 400 MHz!)
    dut.lane_req_valid_i.value = 0b1111
    dut.lane_req_i[0].value = pack_mem_req(src_id=0, pd_id=1, asid=1, op=0, use_va=1, addr=va1)
    dut.lane_req_i[1].value = pack_mem_req(src_id=1, pd_id=1, asid=1, op=1, use_va=1, addr=va1 + 0x10)
    dut.lane_req_i[2].value = pack_mem_req(src_id=2, pd_id=1, asid=1, op=0, use_va=1, addr=va2)
    dut.lane_req_i[3].value = pack_mem_req(src_id=3, pd_id=1, asid=1, op=0, use_va=1, addr=va2 + 0x1000)
    await Timer(1, unit="ps")
    assert int(dut.lane_tr_valid_o.value) == 0b1111, "Expected all 4 TLB lanes to hit in 1 cycle!"
    assert int(dut.lane_tr_pa_o[0].value) == pa1_exp
    assert int(dut.lane_tr_pa_o[1].value) == pa1_exp + 0x10
    assert int(dut.lane_tr_pa_o[2].value) == pa2_exp
    assert int(dut.lane_tr_pa_o[3].value) == pa2_exp + 0x1000
    await RisingEdge(dut.clk)

    # 4. Write to Read-Only 2 MiB Megapage -> Immediate 1-cycle Permission Fault!
    dut.lane_req_valid_i.value = 0b0001
    dut.lane_req_i[0].value = pack_mem_req(src_id=0, pd_id=1, asid=1, op=1, use_va=1, addr=va2)
    await Timer(1, unit="ps")
    assert (int(dut.lane_tr_fault_o.value) & 1) == 1, "Read-only page write MUST fault!"
    assert (int(dut.lane_tr_valid_o.value) & 1) == 0
    await RisingEdge(dut.clk)

    # 5. Cross-Tenant Isolation: Tenant 2 querying VA1 MUST NOT hit Tenant 1's TLB entry!
    dut.lane_req_valid_i.value = 0b0001
    dut.lane_req_i[0].value = pack_mem_req(src_id=0, pd_id=2, asid=1, op=0, use_va=1, addr=va1)
    await Timer(1, unit="ps")
    assert (int(dut.lane_tr_valid_o.value) & 1) == 0, "SECURITY BREACH: Cross-tenant TLB hit!"
    dut.lane_req_valid_i.value = 0
    await RisingEdge(dut.clk)

    # 6. IOTINVAL_PD(pd=1) purges all Tenant 1 TLB entries in 1 cycle!
    dut.inval_valid_i.value = 1
    dut.inval_mode_i.value = 1  # BY_PD
    dut.inval_pd_id_i.value = 1
    await RisingEdge(dut.clk)
    dut.inval_valid_i.value = 0
    dut.lane_req_valid_i.value = 0b0001
    dut.lane_req_i[0].value = pack_mem_req(src_id=0, pd_id=1, asid=1, op=0, use_va=1, addr=va1)
    await Timer(1, unit="ps")
    assert (int(dut.lane_tr_valid_o.value) & 1) == 0, "STALE TLB ENTRY SURVIVED IOTINVAL_PD!"

    save_sim_result("mmu_sv39_ptw_and_tlb", {
        "status": "PASS",
        "tlb_hit_cycles": 1,
        "tlb_hit_ns_at_400mhz": 2.5,
        "parallel_lanes_verified": 4,
        "peak_gtrans_per_s_at_400mhz": 1.6,
        "ptw_4kb_3lvl_cycles": ptw_cycles_4k,
        "ptw_2mb_2lvl_cycles": ptw_cycles_2m,
        "hugepage_verified": True,
        "ro_perm_fault_verified": True,
        "cross_tenant_tlb_iso_verified": True,
        "iotinval_zero_stale_verified": True,
    })


MMU_SOURCES = [
    "rtl/common/aether_pkg.sv",
    "rtl/common/aether_qos_arbiter.sv",
    "rtl/memory/aether_tlb.sv",
    "rtl/memory/aether_ptw.sv",
    "rtl/memory/aether_mem_qos.sv",
    "rtl/memory/aether_mmu_top.sv",
]


def test_mmu():
    run_verilator_test(
        top="aether_mmu_top",
        sources=MMU_SOURCES,
        test_module="verification.unit.test_memory",
        build_name="unit_mmu",
        test_filter="cocotb_test_mmu_sv39_ptw_hugepage_and_inval",
    )
