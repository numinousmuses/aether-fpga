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

    // -------------------------------------------------------------------------
    // Reset-Free Distributed LUTRAM / BRAM Storage (EXP-009 P&R Optimization)
    //
    // Teaching Note:
    // Async reset loops on `btb_tag`, `btb_tgt`, `pht`, and `ras` previously
    // exploded 6,656 bits into discrete flip-flops and giant 64:1 LUT muxes
    // (7,761 LUT4 / 6,216 FFs on ECP5). Keeping async reset strictly on the
    // 64-bit `btb_valid_q` bitmap + `ghr_q` + `ras_sp_q` lets synthesis infer
    // compact distributed RAM / EBR primitives with ~90% fewer FFs and LUTs!
    // -------------------------------------------------------------------------
    (* ram_style = "distributed" *) logic [1:0]  pht_ram     [0:PHT_ENTRIES-1];
    (* ram_style = "distributed" *) logic [23:0] btb_tag_ram [0:BTB_ENTRIES-1];
    (* ram_style = "distributed" *) logic [63:0] btb_tgt_ram [0:BTB_ENTRIES-1];
    (* ram_style = "distributed" *) logic [63:0] ras_ram     [0:7];

    logic [BTB_ENTRIES-1:0] btb_valid_q;
    logic [PHT_W-1:0]       ghr_q;
    logic [2:0]             ras_sp_q;

    initial begin
        for (int i = 0; i < PHT_ENTRIES; i++) pht_ram[i] = 2'b01; // Weakly not-taken
        for (int i = 0; i < BTB_ENTRIES; i++) begin
            btb_tag_ram[i] = 24'd0;
            btb_tgt_ram[i] = 64'd0;
        end
        for (int i = 0; i < 8; i++) ras_ram[i] = 64'd0;
    end

    wire [PHT_W-1:0] q_pht_idx = pc_i[PHT_W+1:2] ^ ghr_q;
    wire [BTB_W-1:0] q_btb_idx = pc_i[BTB_W+1:2];
    wire [23:0]      q_btb_tag = pc_i[BTB_W+25:BTB_W+2];

    wire [23:0] q_tag_rd = btb_tag_ram[q_btb_idx];
    wire [63:0] q_tgt_rd = btb_tgt_ram[q_btb_idx];
    wire [1:0]  q_pht_rd = pht_ram[q_pht_idx];

    wire btb_hit = btb_valid_q[q_btb_idx] && (q_tag_rd == q_btb_tag);

    assign pred_taken_o  = btb_hit && q_pht_rd[1];
    assign pred_target_o = pred_taken_o ? q_tgt_rd : (pc_i + 64'd4);

    wire [PHT_W-1:0] u_pht_idx = upd_pc_i[PHT_W+1:2] ^ ghr_q;
    wire [BTB_W-1:0] u_btb_idx = upd_pc_i[BTB_W+1:2];
    wire [23:0]      u_btb_tag = upd_pc_i[BTB_W+25:BTB_W+2];
    wire [1:0]       u_pht_cur = pht_ram[u_pht_idx];

    // Reset-free RAM writes for true FPGA LUTRAM/BRAM inference
    always_ff @(posedge clk) begin
        if (upd_valid_i) begin
            if (upd_taken_i) begin
                if (u_pht_cur != 2'b11) pht_ram[u_pht_idx] <= u_pht_cur + 2'd1;
                btb_tag_ram[u_btb_idx] <= u_btb_tag;
                btb_tgt_ram[u_btb_idx] <= upd_target_i;
            end else begin
                if (u_pht_cur != 2'b00) pht_ram[u_pht_idx] <= u_pht_cur - 2'd1;
            end
            if (upd_is_call_i) begin
                ras_ram[ras_sp_q] <= upd_ret_addr_i;
            end
        end
    end

    // Lightweight resettable control state (64 + 8 + 3 = 75 FFs total!)
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            btb_valid_q <= '0;
            ghr_q       <= '0;
            ras_sp_q    <= '0;
        end else if (upd_valid_i) begin
            if (upd_taken_i) btb_valid_q[u_btb_idx] <= 1'b1;
            ghr_q <= {ghr_q[PHT_W-2:0], upd_taken_i};
            if (upd_is_call_i)      ras_sp_q <= ras_sp_q + 3'd1;
            else if (upd_is_ret_i)  ras_sp_q <= ras_sp_q - 3'd1;
        end
    end

endmodule
