// =============================================================================
// Subsystem A: FPGA-Native Branch Prediction Unit (aether_bpu.sv)
//
// Teaching Note:
// Branch mispredictions dominate CPI in high-frequency FPGA cores.
// Rather than a complex multi-table ASIC TAGE requiring wide associative tag
// CAMs, we build a BRAM/LUTRAM-friendly hybrid predictor:
//   - GShare PHT: 256-entry 2-bit saturating counters indexed by PC ^ GHR
//   - BTB: 64-entry direct-mapped Branch Target Buffer storing predicted PC
//   - 8-entry Return Address Stack (RAS) for JAL/JALR call-return pairs
// =============================================================================
module aether_bpu #(
    parameter int PHT_ENTRIES = 256,
    parameter int BTB_ENTRIES = 64
) (
    input  logic        clk,
    input  logic        rst_n,

    // Fetch prediction query
    input  logic [63:0] pc_i,
    output logic        pred_taken_o,
    output logic [63:0] pred_target_o,

    // Branch resolution update from Execute stage
    input  logic        upd_valid_i,
    input  logic [63:0] upd_pc_i,
    input  logic        upd_taken_i,
    input  logic [63:0] upd_target_i,
    input  logic        upd_is_call_i,
    input  logic        upd_is_ret_i,
    input  logic [63:0] upd_ret_addr_i
);
    localparam int PHT_W = $clog2(PHT_ENTRIES);
    localparam int BTB_W = $clog2(BTB_ENTRIES);

    logic [1:0]  pht_q [0:PHT_ENTRIES-1];
    logic        btb_valid_q [0:BTB_ENTRIES-1];
    logic [23:0] btb_tag_q   [0:BTB_ENTRIES-1];
    logic [63:0] btb_tgt_q   [0:BTB_ENTRIES-1];
    logic [PHT_W-1:0] ghr_q;

    // 8-entry Return Address Stack
    logic [63:0] ras_q [0:7];
    logic [2:0]  ras_sp_q;

    wire [PHT_W-1:0] q_pht_idx = pc_i[PHT_W+1:2] ^ ghr_q;
    wire [BTB_W-1:0] q_btb_idx = pc_i[BTB_W+1:2];
    wire [23:0]      q_btb_tag = pc_i[BTB_W+25:BTB_W+2];

    wire btb_hit = btb_valid_q[q_btb_idx] && (btb_tag_q[q_btb_idx] == q_btb_tag);

    assign pred_taken_o  = btb_hit && pht_q[q_pht_idx][1];
    assign pred_target_o = pred_taken_o ? btb_tgt_q[q_btb_idx] : (pc_i + 64'd4);

    wire [PHT_W-1:0] u_pht_idx = upd_pc_i[PHT_W+1:2] ^ ghr_q;
    wire [BTB_W-1:0] u_btb_idx = upd_pc_i[BTB_W+1:2];
    wire [23:0]      u_btb_tag = upd_pc_i[BTB_W+25:BTB_W+2];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ghr_q    <= '0;
            ras_sp_q <= '0;
            for (int i = 0; i < PHT_ENTRIES; i++) pht_q[i] <= 2'b01; // Weakly not-taken
            for (int i = 0; i < BTB_ENTRIES; i++) begin
                btb_valid_q[i] <= 1'b0;
                btb_tag_q[i]   <= '0;
                btb_tgt_q[i]   <= '0;
            end
            for (int i = 0; i < 8; i++) ras_q[i] <= '0;
        end else if (upd_valid_i) begin
            // Update 2-bit saturating counter
            if (upd_taken_i) begin
                if (pht_q[u_pht_idx] != 2'b11) pht_q[u_pht_idx] <= pht_q[u_pht_idx] + 2'd1;
                btb_valid_q[u_btb_idx] <= 1'b1;
                btb_tag_q[u_btb_idx]   <= u_btb_tag;
                btb_tgt_q[u_btb_idx]   <= upd_target_i;
            end else begin
                if (pht_q[u_pht_idx] != 2'b00) pht_q[u_pht_idx] <= pht_q[u_pht_idx] - 2'd1;
            end
            ghr_q <= {ghr_q[PHT_W-2:0], upd_taken_i};

            if (upd_is_call_i) begin
                ras_q[ras_sp_q] <= upd_ret_addr_i;
                ras_sp_q        <= ras_sp_q + 3'd1;
            end else if (upd_is_ret_i) begin
                ras_sp_q        <= ras_sp_q - 3'd1;
            end
        end
    end

endmodule
