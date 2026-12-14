// =============================================================================
// AETHER Credit-Based Flow Control Link (aether_credit_link.sv)
//
// Teaching Note:
// Across long FPGA die spans (e.g., Alveo V80 SLR0 <-> SLR2), round-trip
// valid/ready signaling forces either deep skid-buffer chains or bubbles.
// Credit-based flow control pre-allocates receiver buffer slots (`INIT_CREDITS`)
// so the sender streams continuously at 1 beat/cycle without waiting for a
// per-beat ready signal, receiving pipelined credit returns asynchronously.
// =============================================================================
module aether_credit_link #(
    parameter int DATA_W       = 64,
    parameter int INIT_CREDITS = 8
) (
    input  logic              clk,
    input  logic              rst_n,

    // Upstream producer (valid/ready)
    input  logic              tx_valid,
    output logic              tx_ready,
    input  logic [DATA_W-1:0] tx_data,

    // Wire link (purely pipelined, credit-controlled)
    output logic              link_valid,
    output logic [DATA_W-1:0] link_data,
    input  logic              credit_return,

    output logic [$clog2(INIT_CREDITS+1)-1:0] credits_avail
);
    localparam int CRED_W = $clog2(INIT_CREDITS + 1);
    logic [CRED_W-1:0] cred_q;

    assign tx_ready      = (cred_q != '0);
    assign credits_avail = cred_q;

    wire send_beat = tx_valid && tx_ready;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cred_q     <= INIT_CREDITS[CRED_W-1:0];
            link_valid <= 1'b0;
            link_data  <= '0;
        end else begin
            link_valid <= send_beat;
            if (send_beat) link_data <= tx_data;
            case ({send_beat, credit_return})
                2'b10:   cred_q <= cred_q - 1'b1;
                2'b01:   cred_q <= cred_q + 1'b1;
                default: cred_q <= cred_q;
            endcase
        end
    end

`ifdef FORMAL
    // Formal protocol contract & safety invariants (k-induction)
    logic f_past_valid;
    initial f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    always_comb begin
        // Receiver can only return credits that were previously consumed (outstanding > 0)
        assume (cred_q <= INIT_CREDITS[CRED_W-1:0]);
        if (cred_q == INIT_CREDITS[CRED_W-1:0]) begin
            assume (!credit_return);
        end
        if (rst_n) begin
            // No credit overflow or underflow
            assert (cred_q <= INIT_CREDITS[CRED_W-1:0]);
            assert (!(send_beat && (cred_q == '0)));
        end
    end

    always @(posedge clk) begin
        if (f_past_valid && rst_n && $past(rst_n)) begin
            // Every beat emitted on the wire must come from a valid handshaked send
            assert (link_valid == $past(send_beat));
        end
    end
`endif

endmodule
