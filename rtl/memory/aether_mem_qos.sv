// =============================================================================
// Subsystem F: Multi-Tenant HBM/DDR QoS Memory Arbiter (aether_mem_qos.sv)
//
// Teaching Note:
// Routes translated physical memory requests across N_LANES clients onto the
// backing HBM2e/DDR channels using programmable per-lane QoS weights so a
// streaming accelerator cannot starve Aether-RV64 instruction/data fetches!
// =============================================================================
module aether_mem_qos
    import aether_pkg::*;
#(
    parameter int N_LANES = 4
) (
    input  logic                    clk,
    input  logic                    rst_n,
    input  logic [N_LANES-1:0][3:0] lane_weights_i,

    input  logic [N_LANES-1:0]      in_valid_i,
    output logic [N_LANES-1:0]      in_ready_o,
    input  mem_req_t                in_req_i [N_LANES],

    output logic                    mem_valid_o,
    input  logic                    mem_ready_i,
    output mem_req_t                mem_req_o
);
    logic [N_LANES-1:0] gnt;
    logic [$clog2(N_LANES)-1:0] gnt_idx;
    logic gnt_valid;

    aether_qos_arbiter #(.N_REQ(N_LANES)) u_arb (
        .clk       (clk),
        .rst_n     (rst_n),
        .req       (in_valid_i),
        .weight    (lane_weights_i),
        .grant_ack (mem_ready_i),
        .gnt       (gnt),
        .gnt_idx   (gnt_idx),
        .gnt_valid (gnt_valid)
    );

    assign mem_valid_o = gnt_valid;
    assign mem_req_o   = in_req_i[gnt_idx];
    assign in_ready_o  = mem_ready_i ? gnt : '0;

endmodule
