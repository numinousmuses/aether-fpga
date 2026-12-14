// =============================================================================
// Subsystem E: Wire-Speed 512-bit Inline SQL Predicate Filter (aether_sql_filter.sv)
//
// Teaching Note:
// Why Computational Storage achieves 10–20x application speedups:
// In an analytical database scan (`SELECT * FROM table WHERE val > threshold`),
// moving 28 GB/s of raw SSD pages over PCIe into host DRAM just to discard 95%
// of the rows wastes PCIe bandwidth, memory bandwidth, and CPU cores!
//
// `aether_sql_filter` inspects 8 x 64-bit records IN PARALLEL every clock cycle
// (64 B/cyc @ 400 MHz = 25.6 GB/s per lane!), evaluates the configured SQL
// predicate (`EQ, NE, LT, LE, GT, GE, BITMASK`) in 1 registered stage, updates
// an inline XOR/CRC integrity accumulator, and emits ONLY beats containing
// matching records along with an exact 8-bit `match_mask_o` and total count!
// =============================================================================
module aether_sql_filter (
    input  logic        clk,
    input  logic        rst_n,

    // Predicate Configuration
    input  logic        filter_enable_i, // 0 = pass-through, 1 = predicate filter
    input  logic [2:0]  pred_op_i,       // 0=EQ, 1=NE, 2=LT, 3=LE, 4=GT, 5=GE, 6=MASK_NZ
    input  logic [63:0] pred_imm_i,
    input  logic        stat_clear_i,

    // 512-bit Raw NVMe Data Stream Ingress (8 x 64-bit records/beat)
    input  logic        s_valid,
    output logic        s_ready,
    input  logic [511:0] s_tdata,
    input  logic        s_tlast,

    // Filtered Output Stream Egress (zero beats emitted if 0/8 rows match!)
    output logic        m_valid,
    input  logic        m_ready,
    output logic [511:0] m_tdata,
    output logic [7:0]  m_match_mask,
    output logic        m_tlast,

    // Computational Storage Telemetry
    output logic [63:0] stat_rows_scanned_o,
    output logic [63:0] stat_rows_matched_o,
    output logic [63:0] stat_beats_in_o,
    output logic [63:0] stat_beats_out_o,
    output logic [63:0] integrity_checksum_o
);
    function automatic logic eval_pred(
        input logic [2:0]  op,
        input logic [63:0] rec,
        input logic [63:0] imm
    );
        unique case (op)
            3'd0:    return (rec == imm);
            3'd1:    return (rec != imm);
            3'd2:    return (rec <  imm);
            3'd3:    return (rec <= imm);
            3'd4:    return (rec >  imm);
            3'd5:    return (rec >= imm);
            3'd6:    return ((rec & imm) != 64'd0);
            default: return 1'b1;
        endcase
    endfunction

    logic [7:0]  comb_mask;
    logic [3:0]  comb_popcnt;
    logic [63:0] comb_xor;
    logic [511:0] comb_masked_data;

    always_comb begin
        comb_popcnt      = 4'd0;
        comb_xor         = 64'd0;
        comb_masked_data = 512'd0;
        for (int i = 0; i < 8; i++) begin
            logic [63:0] lane;
            lane = s_tdata[i*64 +: 64];
            comb_xor = comb_xor ^ lane;
            comb_mask[i] = filter_enable_i ? eval_pred(pred_op_i, lane, pred_imm_i) : 1'b1;
            if (comb_mask[i]) begin
                comb_popcnt = comb_popcnt + 4'd1;
                comb_masked_data[i*64 +: 64] = lane;
            end
        end
    end

    logic        q_valid;
    logic [511:0] q_tdata;
    logic [7:0]  q_mask;
    logic        q_tlast;

    assign s_ready      = !q_valid || m_ready;
    assign m_valid      = q_valid;
    assign m_tdata      = q_tdata;
    assign m_match_mask = q_mask;
    assign m_tlast      = q_tlast;

    wire emit_beat = s_valid && ((|comb_mask) || s_tlast);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            q_valid              <= 1'b0;
            q_tdata              <= 512'd0;
            q_mask               <= 8'd0;
            q_tlast              <= 1'b0;
            stat_rows_scanned_o  <= 64'd0;
            stat_rows_matched_o  <= 64'd0;
            stat_beats_in_o      <= 64'd0;
            stat_beats_out_o     <= 64'd0;
            integrity_checksum_o <= 64'd0;
        end else begin
            if (stat_clear_i) begin
                stat_rows_scanned_o  <= 64'd0;
                stat_rows_matched_o  <= 64'd0;
                stat_beats_in_o      <= 64'd0;
                stat_beats_out_o     <= 64'd0;
                integrity_checksum_o <= 64'd0;
            end

            if (s_ready) begin
                q_valid <= emit_beat;
                if (s_valid) begin
                    stat_beats_in_o      <= stat_beats_in_o + 64'd1;
                    stat_rows_scanned_o  <= stat_rows_scanned_o + 64'd8;
                    stat_rows_matched_o  <= stat_rows_matched_o + {60'd0, comb_popcnt};
                    integrity_checksum_o <= integrity_checksum_o ^ comb_xor;
                    if (emit_beat) begin
                        q_tdata          <= comb_masked_data;
                        q_mask           <= comb_mask;
                        q_tlast          <= s_tlast;
                        stat_beats_out_o <= stat_beats_out_o + 64'd1;
                    end
                end
            end
        end
    end

endmodule
