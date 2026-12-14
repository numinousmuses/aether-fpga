// =============================================================================
// Subsystem A: FPGA-Native LVT Multi-Ported Register File (aether_regfile.sv)
//
// Teaching Note (The Eric LaForest / FROST LVT Trick!):
// A 2-wide superscalar RV64 core requires 4 Read ports and 2 Write ports
// (4R2W) on 32 x 64-bit registers.
//   - Naive FF implementation: 2,048 FFs + four 32:1 64-bit mux trees = HUGE
//     LUT cost (~4,000 LUTs) and awful routing congestion.
//   - FPGA-native LVT (Live Value Table) implementation:
//     We keep TWO 1W banks (`bank0` written ONLY by port W0, `bank1` written
//     ONLY by port W1). Each bank maps directly into Xilinx Distributed LUTRAM
//     (`RAM32M` / `RAM64M8`)! A tiny 32-bit Flip-Flop vector `lvt_q[31:0]`
//     records which bank holds the most recent write for each register x0..x31.
//     Reading any register simply reads both LUTRAM banks in parallel and
//     selects with a single 2:1 mux (`lvt_q[rs]`)!
//     Result: ~6x fewer LUTs and dramatically shorter critical paths!
// =============================================================================
module aether_regfile (
    input  logic        clk,
    input  logic        rst_n,

    // 4 Asynchronous Read Ports (Lane 0: rs1/rs2, Lane 1: rs1/rs2)
    input  logic [4:0]  r0_addr_i,
    output logic [63:0] r0_data_o,
    input  logic [4:0]  r1_addr_i,
    output logic [63:0] r1_data_o,
    input  logic [4:0]  r2_addr_i,
    output logic [63:0] r2_data_o,
    input  logic [4:0]  r3_addr_i,
    output logic [63:0] r3_data_o,

    // 2 Synchronous Write Ports (Port 0 = older / Slot 0, Port 1 = younger / Slot 1)
    input  logic        w0_en_i,
    input  logic [4:0]  w0_addr_i,
    input  logic [63:0] w0_data_i,

    input  logic        w1_en_i,
    input  logic [4:0]  w1_addr_i,
    input  logic [63:0] w1_data_i
);
    // Two single-write-port banks -> infer cleanly into Xilinx Distributed LUTRAM
    // Teaching Note (CRITICAL FPGA SYNTHESIS RULE!):
    // Real Xilinx LUTRAM (RAM32M/RAM64M8) and BRAM36 primitives DO NOT have an
    // async reset port for memory contents! Putting `if (!rst_n) bank[i] <= 0;`
    // forces synthesis to blow up the array into thousands of FFs + muxes.
    // Instead, keep the RAM write process reset-free (with `initial` for sim)
    // and reset ONLY the 32-bit `lvt_q` flip-flop vector!
    (* ram_style = "distributed" *) logic [63:0] bank0 [0:31];
    (* ram_style = "distributed" *) logic [63:0] bank1 [0:31];

    // Live Value Table: lvt_q[r] == 0 => bank0 is latest; 1 => bank1 is latest
    logic [31:0] lvt_q;

    initial begin
        for (int i = 0; i < 32; i++) begin
            bank0[i] = 64'd0;
            bank1[i] = 64'd0;
        end
    end

    always_ff @(posedge clk) begin
        if (w0_en_i && (w0_addr_i != 5'd0)) begin
            bank0[w0_addr_i] <= w0_data_i;
        end
        if (w1_en_i && (w1_addr_i != 5'd0)) begin
            bank1[w1_addr_i] <= w1_data_i;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lvt_q <= 32'b0;
        end else begin
            // Update LVT: if both write same reg in same cycle, younger (Port 1) wins
            if (w0_en_i && (w0_addr_i != 5'd0) && !(w1_en_i && (w1_addr_i == w0_addr_i))) begin
                lvt_q[w0_addr_i] <= 1'b0;
            end
            if (w1_en_i && (w1_addr_i != 5'd0)) begin
                lvt_q[w1_addr_i] <= 1'b1;
            end
        end
    end

    // Read helper: returns registered architectural state (x0 hardwired to zero).
    // Teaching Note: Reads MUST NOT combinationally bypass same-cycle writeback
    // when Execute and Writeback occur in the same cycle, otherwise `add x2, x2, x6`
    // creates a combinational loop! Writes commit cleanly on posedge clk.
    function automatic logic [63:0] read_reg(input logic [4:0] addr);
        if (addr == 5'd0)
            return 64'd0;
        else
            return lvt_q[addr] ? bank1[addr] : bank0[addr];
    endfunction

    assign r0_data_o = read_reg(r0_addr_i);
    assign r1_data_o = read_reg(r1_addr_i);
    assign r2_data_o = read_reg(r2_addr_i);
    assign r3_data_o = read_reg(r3_addr_i);

endmodule
