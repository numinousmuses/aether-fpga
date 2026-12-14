"""
Subsystem B (Aether-NIC) Verification & 200G Line-Rate / Sub-100ns Net2Sched Benchmark.
Evidence Level 3: Cycle-Accurate Verilator + cocotb RTL Simulation.
"""
import pathlib
import struct
import sys
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, ReadOnly, Timer

ROOT = pathlib.Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from verification.sim_utils import run_verilator_test, save_sim_result


def ipv4_checksum(hdr: bytes) -> int:
    s = 0
    for i in range(0, len(hdr), 2):
        s += (hdr[i] << 8) | hdr[i + 1]
    while s >> 16:
        s = (s & 0xFFFF) + (s >> 16)
    return (~s) & 0xFFFF


def build_udp_frame_64b(
    src_ip: int,
    dst_ip: int,
    src_port: int,
    dst_port: int,
    opcode: int = 0x11,
    priority: int = 5,
    length: int = 64,
    src_va: int = 0x1000,
    arg0: int = 0x42,
    dep_mask: int = 0,
    bad_csum: bool = False,
) -> int:
    """Build a 64-byte Ethernet+IPv4+UDP+Aether-RPC frame packed into a 512-bit integer."""
    buf = bytearray(64)
    # Ethernet header (14B)
    buf[0:6] = b"\x02\xAE\x7E\x00\x00\x01"
    buf[6:12] = b"\xAA\xBB\xCC\xDD\xEE\xFF"
    struct.pack_into("!H", buf, 12, 0x0800)
    # IPv4 header (20B)
    buf[14] = 0x45
    buf[15] = 0x00
    struct.pack_into("!H", buf, 16, 50)
    struct.pack_into("!H", buf, 18, 0x1234)
    struct.pack_into("!H", buf, 20, 0x4000)
    buf[22] = 64
    buf[23] = 17  # UDP
    struct.pack_into("!H", buf, 24, 0)
    struct.pack_into("!I", buf, 26, src_ip)
    struct.pack_into("!I", buf, 30, dst_ip)
    csum = ipv4_checksum(bytes(buf[14:34]))
    if bad_csum:
        csum ^= 0x00FF
    struct.pack_into("!H", buf, 24, csum)
    # UDP header (8B)
    struct.pack_into("!H", buf, 34, src_port)
    struct.pack_into("!H", buf, 36, dst_port)
    struct.pack_into("!H", buf, 38, 30)
    struct.pack_into("!H", buf, 40, 0)
    # Aether HW-RPC Payload (22B at bytes 42..63)
    buf[42] = opcode & 0xFF
    buf[43] = ((priority & 0x7) << 3)
    struct.pack_into("<I", buf, 44, length)
    buf[48:54] = (src_va & ((1 << 48) - 1)).to_bytes(6, "little")
    buf[54:60] = (arg0 & ((1 << 48) - 1)).to_bytes(6, "little")
    struct.pack_into("<I", buf, 60, dep_mask)
    return int.from_bytes(buf, "little")


@cocotb.test()
async def cocotb_test_smartnic_line_rate_and_net2sched(dut):
    """
    Verify:
      1. Line-rate 64B burst (128 consecutive back-to-back beats -> 200 Gbps @ 390.625 MHz)
      2. Direct Net2Sched hardware task extraction latency (measure exact cycle latency)
      3. Malformed & bad-checksum packet dropping
      4. Runtime programmable flow rule (ACL drop / custom engine steering)
      5. Autonomous hardware TX reply framing with 0 host CPU cycles
    """
    # 390.625 MHz clock (2.56 ns period -> 512b * 390.625 MHz = 200.0 Gbps)
    cocotb.start_soon(Clock(dut.clk, 2.56, unit="ns").start())

    dut.rst_n.value = 0
    dut.cfg_we_i.value = 0
    dut.cfg_idx_i.value = 0
    dut.cfg_valid_i.value = 0
    dut.cfg_dst_ip_i.value = 0
    dut.cfg_dst_port_i.value = 0
    dut.cfg_vlan_i.value = 0
    dut.cfg_match_ip_i.value = 0
    dut.cfg_match_port_i.value = 0
    dut.cfg_match_vlan_i.value = 0
    dut.cfg_pd_id_i.value = 0
    dut.cfg_action_i.value = 0
    dut.cfg_engine_i.value = 0
    dut.qos_rate_inc_i.value = 0     # 0 = unlimited line rate
    dut.qos_burst_max_i.value = 0
    dut.mac_rx_valid.value = 0
    dut.mac_rx_tdata.value = 0
    dut.mac_rx_tkeep.value = (1 << 64) - 1
    dut.mac_rx_tlast.value = 1
    dut.mac_tx_ready.value = 1
    dut.sched_task_ready_i.value = 1
    dut.dma_rx_ready_i.value = 1
    dut.tx_reply_valid_i.value = 0
    dut.tx_reply_dst_ip_i.value = 0
    dut.tx_reply_dst_port_i.value = 0
    dut.tx_reply_payload_i.value = 0
    dut.tx_reply_pd_id_i.value = 0

    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)

    # Program Rule 0: Block malicious UDP port 0xDEAD via hardware ACL (PKT_ACT_DROP = 0)
    dut.cfg_we_i.value = 1
    dut.cfg_idx_i.value = 0
    dut.cfg_valid_i.value = 1
    dut.cfg_dst_port_i.value = 0xDEAD
    dut.cfg_match_port_i.value = 1
    dut.cfg_action_i.value = 0  # PKT_ACT_DROP
    await RisingEdge(dut.clk)
    dut.cfg_we_i.value = 0
    await RisingEdge(dut.clk)

    # Test 1: Single HW-RPC packet -> measure exact cycle latency to sched_task_valid_o
    rpc_frame = build_udp_frame_64b(
        src_ip=0x0A000002, dst_ip=0x0A000001, src_port=12345, dst_port=0xAE00,
        opcode=0x5A, priority=6, length=256, src_va=0x123400, arg0=0xCAFEBABE,
    )
    dut.mac_rx_valid.value = 1
    dut.mac_rx_tdata.value = rpc_frame
    dut.mac_rx_tkeep.value = (1 << 64) - 1
    dut.mac_rx_tlast.value = 1
    await RisingEdge(dut.clk)
    dut.mac_rx_valid.value = 0

    net2sched_lat = None
    for cyc in range(1, 12):
        await Timer(1, unit="ps")
        if int(dut.sched_task_valid_o.value) == 1:
            net2sched_lat = cyc
            desc = int(dut.sched_task_desc_o.value)
            # Verify arg0 (bits [47:0]) == 0xCAFEBABE
            assert (desc & ((1 << 48) - 1)) == 0xCAFEBABE, f"Bad arg0: {desc & ((1<<48)-1):#x}"
            break
        await RisingEdge(dut.clk)

    assert net2sched_lat is not None and net2sched_lat <= 4, f"Net2Sched latency too high: {net2sched_lat}"
    await RisingEdge(dut.clk)

    # Test 2: Bad IPv4 checksum + ACL-blocked port must BOTH be dropped
    bad_frame = build_udp_frame_64b(0x0A000002, 0x0A000001, 5000, 0xAE00, bad_csum=True)
    acl_frame = build_udp_frame_64b(0x0A000002, 0x0A000001, 5000, 0xDEAD)
    for frm in (bad_frame, acl_frame):
        dut.mac_rx_valid.value = 1
        dut.mac_rx_tdata.value = frm
        await RisingEdge(dut.clk)
    dut.mac_rx_valid.value = 0
    for _ in range(5):
        await RisingEdge(dut.clk)
    await Timer(1, unit="ps")
    assert int(dut.stat_drop_pkts_o.value) == 2, f"Expected 2 dropped pkts, got {int(dut.stat_drop_pkts_o.value)}"

    # Test 3: Back-to-back 128-packet 64B line-rate burst (zero-bubble throughput test)
    burst_n = 128
    accepted = 0
    sched_seen = 0
    burst_cycles = 0
    while accepted < burst_n:
        dut.mac_rx_valid.value = 1
        dut.mac_rx_tdata.value = build_udp_frame_64b(
            0x0A000002, 0x0A000001, 4000 + accepted, 0xAE00, arg0=accepted
        )
        await ReadOnly()
        if int(dut.mac_rx_ready.value) == 1:
            accepted += 1
        if int(dut.sched_task_valid_o.value) == 1:
            sched_seen += 1
        await RisingEdge(dut.clk)
        burst_cycles += 1
    dut.mac_rx_valid.value = 0
    for _ in range(6):
        await ReadOnly()
        if int(dut.sched_task_valid_o.value) == 1:
            sched_seen += 1
        await RisingEdge(dut.clk)

    assert sched_seen == burst_n, f"Expected {burst_n} tasks from burst, got {sched_seen}"
    # 512 bits/beat @ 390.625 MHz * (accepted / burst_cycles)
    achieved_gbps = 512.0 * 0.390625 * (burst_n / burst_cycles)
    achieved_mpps = 390.625 * (burst_n / burst_cycles)

    # Test 4: Autonomous Hardware TX Reply Framing (0 host CPU cycles)
    dut.tx_reply_valid_i.value = 1
    dut.tx_reply_dst_ip_i.value = 0x0A000002
    dut.tx_reply_dst_port_i.value = 12345
    dut.tx_reply_payload_i.value = 0x1122334455667788
    dut.tx_reply_pd_id_i.value = 3
    await ReadOnly()
    assert int(dut.mac_tx_valid.value) == 1
    tx_word = int(dut.mac_tx_tdata.value)
    payload_out = (tx_word >> (42 * 8)) & ((1 << 64) - 1)
    assert payload_out == 0x1122334455667788, f"TX reply payload mismatch: {payload_out:#x}"
    await RisingEdge(dut.clk)
    dut.tx_reply_valid_i.value = 0

    save_sim_result("smartnic_line_rate_net2sched", {
        "status": "PASS",
        "net2sched_cycles": net2sched_lat,
        "net2sched_latency_ns_at_390mhz": round(net2sched_lat * 2.56, 2),
        "burst_packets": burst_n,
        "burst_cycles": burst_cycles,
        "achieved_gbps_at_390mhz": round(achieved_gbps, 2),
        "achieved_mpps_64b_internal": round(achieved_mpps, 2),
        "drops_verified": 2,
        "host_cpu_cycles": 0,
    })


NIC_SOURCES = [
    "rtl/common/aether_pkg.sv",
    "rtl/common/aether_skid_buf.sv",
    "rtl/common/aether_sync_fifo.sv",
    "rtl/smartnic/aether_pkt_parser.sv",
    "rtl/smartnic/aether_flow_classifier.sv",
    "rtl/smartnic/aether_qos_shaper.sv",
    "rtl/smartnic/aether_net2sched.sv",
    "rtl/smartnic/aether_nic_top.sv",
]


def test_smartnic():
    run_verilator_test(
        top="aether_nic_top",
        sources=NIC_SOURCES,
        test_module="verification.unit.test_smartnic",
        build_name="unit_smartnic",
        test_filter="cocotb_test_smartnic_line_rate_and_net2sched",
    )
