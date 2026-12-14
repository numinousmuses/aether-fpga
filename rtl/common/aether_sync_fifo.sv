// =============================================================================
// AETHER Synchronous FWFT FIFO (aether_sync_fifo.sv)
//
// Teaching Note:
// First-Word-Fall-Through (FWFT) FIFOs present the head element immediately on
// `rd_data` whenever `!empty`, matching AXI4-Stream valid/ready semantics.
// For small depths (<= 64), synthesis maps `mem` to Xilinx Distributed LUTRAM
// (RAM64M8); for larger depths (>= 256), it maps cleanly to BRAM36E2.
// =============================================================================
module aether_sync_fifo #(
    parameter int DATA_W = 64,
    parameter int DEPTH  = 16  // Must be a power of 2 >= 2
) (
    input  logic                      clk,
    input  logic                      rst_n,

    input  logic                      wr_valid,
    output logic                      wr_ready,
    input  logic [DATA_W-1:0]         wr_data,

    output logic                      rd_valid,
    input  logic                      rd_ready,
    output logic [DATA_W-1:0]         rd_data,

    output logic [$clog2(DEPTH):0]    count
);
    localparam int PTR_W = $clog2(DEPTH);

    logic [DATA_W-1:0] mem [0:DEPTH-1];
    logic [PTR_W:0]    wr_ptr_q, rd_ptr_q;

    wire empty = (wr_ptr_q == rd_ptr_q);
    wire full  = (wr_ptr_q[PTR_W] != rd_ptr_q[PTR_W]) &&
                 (wr_ptr_q[PTR_W-1:0] == rd_ptr_q[PTR_W-1:0]);

    assign wr_ready = !full;
    assign rd_valid = !empty;
    assign rd_data  = mem[rd_ptr_q[PTR_W-1:0]];
    assign count    = wr_ptr_q - rd_ptr_q;

    wire do_wr = wr_valid && wr_ready;
    wire do_rd = rd_valid && rd_ready;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_ptr_q <= '0;
            rd_ptr_q <= '0;
        end else begin
            if (do_wr) begin
                mem[wr_ptr_q[PTR_W-1:0]] <= wr_data;
                wr_ptr_q <= wr_ptr_q + 1'b1;
            end
            if (do_rd) begin
                rd_ptr_q <= rd_ptr_q + 1'b1;
            end
        end
    end

`ifdef FORMAL
    logic f_past_valid;
    initial f_past_valid = 1'b0;
    always_ff @(posedge clk) f_past_valid <= 1'b1;

    always_comb begin
        if (!f_past_valid) assume (!rst_n);
        if (rst_n) begin
            assert (count <= DEPTH[PTR_W:0]);
            assert (!(full && empty));
        end
    end
`endif

endmodule
