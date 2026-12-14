// =============================================================================
// AETHER Parameterized Split Request/Response Interconnect (aether_xbar.sv)
//
// Teaching Note:
// Rather than forcing every high-bandwidth streaming datapath through a giant
// monolithic AXI crossbar, AETHER uses this lightweight parameterized crossbar
// specifically for unified memory & CSR transactions (`mem_req_t`/`mem_resp_t`),
// while keeping SmartNIC <-> Scheduler <-> Storage on dedicated point-to-point
// 512-bit streaming lanes.
//
// Address decoding uses upper address bits [ADDR_SEL_HI:ADDR_SEL_LO] to route
// to N_SLAVES (e.g., HBM channels, scratchpad, CSR banks) with WDRR arbitration
// per slave and response steering via `src_id`.
// =============================================================================
module aether_xbar
    import aether_pkg::*;
#(
    parameter int N_MASTERS   = 4,
    parameter int N_SLAVES    = 2,
    parameter int SLAVE_BIT_LO = 20 // 1 MiB per slave region by default
) (
    input  logic                      clk,
    input  logic                      rst_n,

    // Master ports (CPU, NIC DMA, Storage DMA, Accelerators)
    input  logic [N_MASTERS-1:0]      m_req_valid,
    output logic [N_MASTERS-1:0]      m_req_ready,
    input  mem_req_t                  m_req [N_MASTERS],

    output logic [N_MASTERS-1:0]      m_resp_valid,
    input  logic [N_MASTERS-1:0]      m_resp_ready,
    output mem_resp_t                 m_resp [N_MASTERS],

    // Slave ports (HBM banks, MMU/DRAM, CSRs)
    output logic [N_SLAVES-1:0]       s_req_valid,
    input  logic [N_SLAVES-1:0]       s_req_ready,
    output mem_req_t                  s_req [N_SLAVES],

    input  logic [N_SLAVES-1:0]       s_resp_valid,
    output logic [N_SLAVES-1:0]       s_resp_ready,
    input  mem_resp_t                 s_resp [N_SLAVES]
);
    localparam int S_W = (N_SLAVES > 1) ? $clog2(N_SLAVES) : 1;
    localparam int M_W = (N_MASTERS > 1) ? $clog2(N_MASTERS) : 1;

    // Per-master target slave decode
    logic [S_W-1:0] m_target_s [N_MASTERS];
    always_comb begin
        for (int m = 0; m < N_MASTERS; m++) begin
            if (N_SLAVES == 1)
                m_target_s[m] = '0;
            else
                m_target_s[m] = m_req[m].addr[SLAVE_BIT_LO +: S_W];
        end
    end

    // Per-slave request arbitration
    logic [N_SLAVES-1:0][N_MASTERS-1:0] s_req_vec;
    logic [N_SLAVES-1:0][N_MASTERS-1:0] s_gnt_vec;
    logic [N_SLAVES-1:0][M_W-1:0]       s_gnt_idx;
    logic [N_SLAVES-1:0]                s_gnt_val;

    always_comb begin
        for (int s = 0; s < N_SLAVES; s++) begin
            for (int m = 0; m < N_MASTERS; m++) begin
                s_req_vec[s][m] = m_req_valid[m] && (m_target_s[m] == s[S_W-1:0]);
            end
        end
    end

    genvar gs;
    generate
        for (gs = 0; gs < N_SLAVES; gs++) begin : gen_slave_arb
            logic [N_MASTERS-1:0][3:0] weights;
            always_comb begin
                for (int m = 0; m < N_MASTERS; m++) weights[m] = 4'd2;
            end
            aether_qos_arbiter #(.N_REQ(N_MASTERS)) u_arb (
                .clk       (clk),
                .rst_n     (rst_n),
                .req       (s_req_vec[gs]),
                .weight    (weights),
                .grant_ack (s_req_ready[gs]),
                .gnt       (s_gnt_vec[gs]),
                .gnt_idx   (s_gnt_idx[gs]),
                .gnt_valid (s_gnt_val[gs])
            );

            always_comb begin
                s_req_valid[gs] = s_gnt_val[gs];
                s_req[gs]       = m_req[s_gnt_idx[gs]];
                // Stamp master index into src_id so response routes back accurately
                s_req[gs].src_id = {{(4-M_W){1'b0}}, s_gnt_idx[gs]};
            end
        end
    endgenerate

    // Backpressure back to masters
    always_comb begin
        for (int m = 0; m < N_MASTERS; m++) begin
            m_req_ready[m] = 1'b0;
            for (int s = 0; s < N_SLAVES; s++) begin
                if (s_gnt_vec[s][m] && s_req_ready[s]) begin
                    m_req_ready[m] = 1'b1;
                end
            end
        end
    end

    // Response routing from slaves back to masters based on resp.src_id
    always_comb begin
        for (int m = 0; m < N_MASTERS; m++) begin
            m_resp_valid[m] = 1'b0;
            m_resp[m]       = '0;
        end
        for (int s = 0; s < N_SLAVES; s++) begin
            s_resp_ready[s] = 1'b0;
        end
        for (int m = 0; m < N_MASTERS; m++) begin
            for (int s = 0; s < N_SLAVES; s++) begin
                if (!m_resp_valid[m] && s_resp_valid[s] && (s_resp[s].src_id[M_W-1:0] == m[M_W-1:0])) begin
                    m_resp_valid[m] = 1'b1;
                    m_resp[m]       = s_resp[s];
                    s_resp_ready[s] = m_resp_ready[m];
                end
            end
        end
    end

endmodule
