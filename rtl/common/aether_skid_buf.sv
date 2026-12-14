// =============================================================================
// AETHER Zero-Bubble Registered Skid Buffer (aether_skid_buf.sv)
//
// Teaching Note:
// Why is this 45-line module the secret to hitting 400+ MHz on an FPGA?
// In a naive valid/ready pipeline, `in_ready = out_ready || !valid_q` creates
// a combinational path from downstream `out_ready` all the way back to upstream
// `in_ready`. Across 5 modules or an SLR crossing, that single `ready` wire
// becomes the critical path!
//
// A 2-entry skid buffer registers BOTH the forward (`out_valid/out_data`) AND
// backward (`in_ready`) paths while sustaining 100% throughput (1 beat/cycle,
// zero bubbles). When downstream stalls, 1 extra beat "skids" into `skid_data`.
// =============================================================================
module aether_skid_buf #(
    parameter int DATA_W = 64
) (
    input  logic              clk,
    input  logic              rst_n,

    input  logic              in_valid,
    output logic              in_ready,
    input  logic [DATA_W-1:0] in_data,

    output logic              out_valid,
    input  logic              out_ready,
    output logic [DATA_W-1:0] out_data
);
    logic              main_valid_q, skid_valid_q;
    logic [DATA_W-1:0] main_data_q,  skid_data_q;

    // Registered outputs — ZERO combinational path from inputs to outputs!
    assign out_valid = main_valid_q;
    assign out_data  = main_data_q;
    assign in_ready  = !skid_valid_q;

    wire accept_in  = in_valid  && in_ready;
    wire accept_out = out_valid && out_ready;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            main_valid_q <= 1'b0;
            skid_valid_q <= 1'b0;
            main_data_q  <= '0;
            skid_data_q  <= '0;
        end else begin
            if (!skid_valid_q) begin
                // Normal streaming state: skid slot is empty
                if (accept_in) begin
                    if (!main_valid_q || accept_out) begin
                        // Downstream empty or draining -> load main directly
                        main_valid_q <= 1'b1;
                        main_data_q  <= in_data;
                    end else begin
                        // Downstream stalled -> capture beat into skid slot
                        skid_valid_q <= 1'b1;
                        skid_data_q  <= in_data;
                    end
                end else if (accept_out) begin
                    main_valid_q <= 1'b0;
                end
            end else begin
                // Skid slot occupied (in_ready == 0): wait for downstream drain
                if (accept_out) begin
                    main_valid_q <= 1'b1;
                    main_data_q  <= skid_data_q;
                    skid_valid_q <= 1'b0;
                end
            end
        end
    end

`ifdef FORMAL
    // Formal reset assumption + inductive invariant verified by SymbiYosys:
    // 1. Design begins in reset (`!rst_n` on cycle 0).
    // 2. Skid slot can never be valid while main slot is empty.
    logic f_past_valid;
    initial f_past_valid = 1'b0;
    always_ff @(posedge clk) f_past_valid <= 1'b1;

    always_comb begin
        if (!f_past_valid) assume (!rst_n);
        if (rst_n) begin
            assert (!(skid_valid_q && !main_valid_q));
            assert (in_ready == !skid_valid_q);
        end
    end
`endif

endmodule
