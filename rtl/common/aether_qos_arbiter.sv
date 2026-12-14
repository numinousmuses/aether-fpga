// =============================================================================
// AETHER Weighted Deficit Round-Robin (WDRR) QoS Arbiter (aether_qos_arbiter.sv)
//
// Teaching Note:
// Multi-tenant FPGAs suffer severe "noisy-neighbor" starvation under naive
// fixed-priority arbitration. Pure round-robin prevents starvation, but cannot
// enforce tenant bandwidth SLAs (e.g., Tenant 0 gets 4x the HBM bandwidth of
// Tenant 1).
//
// This arbiter combines:
//   - Rotating masked priority grant (standard FPGA-friendly 2-vector trick)
//   - Per-requester 4-bit weight credits (`weight[i]`) that decrement on grant
//     and replenish automatically whenever all active requesters hit 0 credits.
//   - Single-cycle grant latency, guaranteed one-hot output, zero starvation.
// =============================================================================
module aether_qos_arbiter #(
    parameter int N_REQ = 4
) (
    input  logic                    clk,
    input  logic                    rst_n,
    input  logic [N_REQ-1:0]        req,
    input  logic [N_REQ-1:0][3:0]   weight,      // 1..15 cycles per epoch (0 treated as 1)
    input  logic                    grant_ack,   // Advance state when transaction accepted
    output logic [N_REQ-1:0]        gnt,
    output logic [$clog2(N_REQ)-1:0] gnt_idx,
    output logic                    gnt_valid
);
    localparam int IDX_W = (N_REQ > 1) ? $clog2(N_REQ) : 1;

    logic [N_REQ-1:0][3:0] credit_q;
    logic [IDX_W-1:0]      rr_ptr_q;

    logic [N_REQ-1:0]      elig_req;
    logic [N_REQ-1:0]      eff_req;

    // Requesters with remaining credits are eligible; if none of the active
    // requesters have credits left, fall back to all active requesters (work-conserving).
    always_comb begin
        for (int i = 0; i < N_REQ; i++) begin
            elig_req[i] = req[i] && (credit_q[i] != 4'd0);
        end
        eff_req = (|elig_req) ? elig_req : req;
    end

    // Rotating priority grant starting from rr_ptr_q
    always_comb begin
        gnt       = '0;
        gnt_idx   = '0;
        gnt_valid = 1'b0;
        for (int k = 0; k < N_REQ; k++) begin
            int idx;
            idx = (int'(rr_ptr_q) + k) % N_REQ;
            if (!gnt_valid && eff_req[idx]) begin
                gnt[idx]  = 1'b1;
                gnt_idx   = idx[IDX_W-1:0];
                gnt_valid = 1'b1;
            end
        end
    end

    wire replenish = (|req) && !(|elig_req);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rr_ptr_q <= '0;
            for (int i = 0; i < N_REQ; i++) begin
                credit_q[i] <= 4'd1;
            end
        end else begin
            if (replenish) begin
                for (int i = 0; i < N_REQ; i++) begin
                    credit_q[i] <= (weight[i] == 4'd0) ? 4'd1 : weight[i];
                end
            end else if (gnt_valid && grant_ack) begin
                if (credit_q[gnt_idx] > 4'd1) begin
                    credit_q[gnt_idx] <= credit_q[gnt_idx] - 4'd1;
                end else begin
                    credit_q[gnt_idx] <= 4'd0;
                    rr_ptr_q <= (int'(gnt_idx) + 1 == N_REQ) ? '0 : (gnt_idx + 1'b1);
                end
            end
        end
    end

`ifdef FORMAL
    // Formal proof: Grant is always strictly one-hot (or zero) and only grants active reqs
    always_comb begin
        if (rst_n) begin
            assert ((gnt & ~req) == '0);
            assert ($onehot0(gnt));
            assert (gnt_valid == (|req));
        end
    end
`endif

endmodule
