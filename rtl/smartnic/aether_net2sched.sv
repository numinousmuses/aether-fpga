// =============================================================================
// Subsystem B: Direct Network-to-Scheduler Fast Path (aether_net2sched.sv)
//
// Teaching Note:
// This is where AETHER breaks the conventional host-CPU bottleneck!
// When an incoming UDP packet matches `PKT_ACT_NET2SCHED`, `PKT_ACT_FIN_EXEC`,
// or `PKT_ACT_STOR_QUERY`, Aether-NIC extracts the 22-byte hardware-RPC header
// directly from bytes 42..63 of Beat 0 and synthesizes a 256-bit `task_desc_t`
// directly to Subsystem C (`Aether-Sched`) in 1 clock cycle, with ZERO PCIe trips,
// ZERO host interrupts, ZERO host CPU instructions!
//
// Aether HW-RPC Payload Layout (starting at byte offset 42 of non-VLAN IPv4/UDP):
//   Bytes 42    : opcode[7:0]
//   Bytes 43    : {flags[1:0], priority[2:0], engine_override[2:0]}
//   Bytes 44..47: length[31:0] (little-endian)
//   Bytes 48..53: src_va[47:0] (or Storage LBA / Symbol ID)
//   Bytes 54..59: arg0[47:0]   (or SQL Filter Immediate / Limit Price)
//   Bytes 60..63: dep_mask[31:0]
// =============================================================================
module aether_net2sched
    import aether_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,

    input  logic        s_valid,
    output logic        s_ready,
    input  logic [511:0] s_tdata,
    input  logic        s_sof,
    input  pkt_meta_t   s_meta,
    input  engine_type_e s_engine,

    output logic        task_valid_o,
    input  logic        task_ready_i,
    output task_desc_t  task_desc_o
);
    wire is_sched_pkt = s_valid && s_sof &&
                        ((s_meta.action == PKT_ACT_NET2SCHED) ||
                         (s_meta.action == PKT_ACT_FIN_EXEC)  ||
                         (s_meta.action == PKT_ACT_STOR_QUERY));

    logic       q_valid;
    task_desc_t q_desc;

    assign s_ready      = !q_valid || task_ready_i;
    assign task_valid_o = q_valid;
    assign task_desc_o  = q_desc;

    // Payload starts at byte 42 (bit 336, 176 bits = 22B) for standard Eth+IPv4+UDP.
    // With 4B 802.1Q VLAN tag, bytes 46..63 carry 18B (144 bits) in beat 0 (dep_mask=0).
    wire has_vlan = (s_meta.vlan_id != 12'd0);
    wire [175:0] rpc_payload = has_vlan ? {32'd0, s_tdata[511:368]} : s_tdata[511:336];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            q_valid <= 1'b0;
            q_desc  <= '0;
        end else if (s_ready) begin
            q_valid <= is_sched_pkt;
            if (is_sched_pkt) begin
                q_desc.opcode       <= rpc_payload[7:0];
                q_desc.engine       <= s_engine;
                q_desc.priority_lvl <= rpc_payload[13:11];
                q_desc.flags        <= rpc_payload[15:14];
                q_desc.length       <= rpc_payload[47:16];
                q_desc.src_va       <= rpc_payload[95:48];
                q_desc.arg0         <= rpc_payload[143:96];
                q_desc.dep_mask     <= rpc_payload[175:144];
                q_desc.dst_va       <= {s_meta.src_ip, s_meta.src_port}; // Reply endpoint!
                q_desc.pd_id        <= s_meta.pd_id;
                q_desc.asid         <= {4'd0, s_meta.vlan_id};
                q_desc.deadline     <= 16'h0100;
            end
        end
    end

endmodule
