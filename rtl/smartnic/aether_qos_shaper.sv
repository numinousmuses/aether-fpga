// =============================================================================
// Subsystem B: Per-Tenant Token-Bucket QoS Shaper & PTP Timer (aether_qos_shaper.sv)
//
// Teaching Note:
// Multi-tenant SmartNICs must prevent a single tenant from saturating egress
// bandwidth or starving latency-sensitive flows (e.g., market data or RDMA ACKs).
// Each of the 8 hardware queues maintains a token bucket that refills at a
// programmable rate (`rate_inc[q]`) up to `burst_max[q]`, plus a free-running
// 64-bit hardware PTP cycle/nanosecond timestamp counter for deterministic
// wire-to-accelerator latency telemetry.
// =============================================================================
module aether_qos_shaper #(
    parameter int N_QUEUES = 8
) (
    input  logic        clk,
    input  logic        rst_n,

    // Per-queue rate config (tokens per cycle; 0 = unlimited line-rate)
    input  logic [N_QUEUES-1:0][15:0] rate_inc_i,
    input  logic [N_QUEUES-1:0][15:0] burst_max_i,

    // Admission check for a packet beat on queue q
    input  logic        chk_valid_i,
    input  logic [2:0]  chk_queue_i,
    input  logic [7:0]  chk_bytes_i,
    output logic        chk_allow_o,

    // Hardware PTP timestamp (64-bit monotonic tick counter)
    output logic [63:0] ptp_time_o
);
    logic [63:0] ptp_q;
    logic [15:0] tokens_q [0:N_QUEUES-1];

    assign ptp_time_o = ptp_q;

    wire unlimited = (rate_inc_i[chk_queue_i] == 16'd0);
    assign chk_allow_o = unlimited || (tokens_q[chk_queue_i] >= {8'd0, chk_bytes_i});

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ptp_q <= 64'd0;
            for (int i = 0; i < N_QUEUES; i++) begin
                tokens_q[i] <= 16'h1000;
            end
        end else begin
            ptp_q <= ptp_q + 64'd1;
            for (int i = 0; i < N_QUEUES; i++) begin
                logic [16:0] refilled;
                logic [15:0] capped;
                refilled = {1'b0, tokens_q[i]} + {1'b0, rate_inc_i[i]};
                capped   = (refilled > {1'b0, burst_max_i[i]}) ? burst_max_i[i] : refilled[15:0];
                if (chk_valid_i && (chk_queue_i == i[2:0]) && chk_allow_o && !unlimited) begin
                    tokens_q[i] <= (capped >= {8'd0, chk_bytes_i}) ? (capped - {8'd0, chk_bytes_i}) : 16'd0;
                end else begin
                    tokens_q[i] <= capped;
                end
            end
        end
    end

endmodule
