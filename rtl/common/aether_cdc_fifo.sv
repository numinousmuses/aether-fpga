// =============================================================================
// AETHER Dual-Clock Asynchronous CDC FIFO (aether_cdc_fifo.sv)
//
// Teaching Note:
// Aether-NIC runs at 390.625 MHz (200G Ethernet), Aether-Store at 350 MHz, and
// Aether-Core/Sched/MMU at 400 MHz. Crossing asynchronous clock domains with
// binary pointers causes catastrophic multi-bit skew corruption.
//
// Classic Cummings/Sunburst Gray-code CDC architecture:
//   - Only 1 bit toggles per pointer increment in Gray code -> metastability
//     on a synchronizing flip-flop can only resolve to the old or new count,
//     NEVER a garbage middle value.
//   - Two-stage ASYNC_REG flip-flop chains bound MTBF well beyond cosmic age.
// =============================================================================
module aether_cdc_fifo #(
    parameter int DATA_W = 64,
    parameter int DEPTH  = 16 // Power of 2 >= 4
) (
    input  logic              wr_clk,
    input  logic              wr_rst_n,
    input  logic              wr_valid,
    output logic              wr_ready,
    input  logic [DATA_W-1:0] wr_data,

    input  logic              rd_clk,
    input  logic              rd_rst_n,
    output logic              rd_valid,
    input  logic              rd_ready,
    output logic [DATA_W-1:0] rd_data
);
    localparam int PTR_W = $clog2(DEPTH);

    logic [DATA_W-1:0] mem [0:DEPTH-1];

    // Write domain pointers (binary & Gray)
    logic [PTR_W:0] wr_bin_q, wr_gray_q;
    (* ASYNC_REG = "TRUE" *) logic [PTR_W:0] rd_gray_sync1_q, rd_gray_sync2_q;

    // Read domain pointers (binary & Gray)
    logic [PTR_W:0] rd_bin_q, rd_gray_q;
    (* ASYNC_REG = "TRUE" *) logic [PTR_W:0] wr_gray_sync1_q, wr_gray_sync2_q;

    function automatic logic [PTR_W:0] bin2gray(input logic [PTR_W:0] b);
        return b ^ (b >> 1);
    endfunction

    // Full check in write domain: top 2 Gray bits inverted, lower bits equal
    wire [PTR_W:0] wr_bin_next  = wr_bin_q + ((wr_valid && wr_ready) ? 1'b1 : 1'b0);
    wire [PTR_W:0] wr_gray_next = bin2gray(wr_bin_next);
    wire wr_full = (wr_gray_q == {~rd_gray_sync2_q[PTR_W:PTR_W-1], rd_gray_sync2_q[PTR_W-2:0]});
    assign wr_ready = !wr_full;

    always_ff @(posedge wr_clk or negedge wr_rst_n) begin
        if (!wr_rst_n) begin
            wr_bin_q        <= '0;
            wr_gray_q       <= '0;
            rd_gray_sync1_q <= '0;
            rd_gray_sync2_q <= '0;
        end else begin
            rd_gray_sync1_q <= rd_gray_q;
            rd_gray_sync2_q <= rd_gray_sync1_q;
            if (wr_valid && wr_ready) begin
                mem[wr_bin_q[PTR_W-1:0]] <= wr_data;
                wr_bin_q  <= wr_bin_next;
                wr_gray_q <= wr_gray_next;
            end
        end
    end

    // Empty check in read domain: Gray pointers equal
    wire [PTR_W:0] rd_bin_next  = rd_bin_q + ((rd_valid && rd_ready) ? 1'b1 : 1'b0);
    wire [PTR_W:0] rd_gray_next = bin2gray(rd_bin_next);
    wire rd_empty = (rd_gray_q == wr_gray_sync2_q);
    assign rd_valid = !rd_empty;
    assign rd_data  = mem[rd_bin_q[PTR_W-1:0]];

    always_ff @(posedge rd_clk or negedge rd_rst_n) begin
        if (!rd_rst_n) begin
            rd_bin_q        <= '0;
            rd_gray_q       <= '0;
            wr_gray_sync1_q <= '0;
            wr_gray_sync2_q <= '0;
        end else begin
            wr_gray_sync1_q <= wr_gray_q;
            wr_gray_sync2_q <= wr_gray_sync1_q;
            if (rd_valid && rd_ready) begin
                rd_bin_q  <= rd_bin_next;
                rd_gray_q <= rd_gray_next;
            end
        end
    end

endmodule
