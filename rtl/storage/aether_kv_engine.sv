// =============================================================================
// Subsystem E: Near-Storage Multi-Tenant Hardware KV Index (aether_kv_engine.sv)
//
// Teaching Note:
// Accelerates hot key-value lookups and storage metadata indexing in 1 clock
// cycle using a BRAM-friendly direct-mapped hash table tagged with `(pd_id, key)`
// so tenants can never read or overwrite another tenant's KV entries.
// =============================================================================
module aether_kv_engine
    import aether_pkg::*;
#(
    parameter int N_ENTRIES = 64
) (
    input  logic        clk,
    input  logic        rst_n,

    input  logic        req_valid_i,
    input  pd_id_t      req_pd_id_i,
    input  logic [1:0]  req_op_i,      // 0=GET, 1=PUT, 2=DEL
    input  logic [63:0] req_key_i,
    input  logic [63:0] req_val_i,

    output logic        resp_valid_o,
    output logic        resp_hit_o,
    output logic [63:0] resp_val_o
);
    localparam int IDX_W = $clog2(N_ENTRIES);

    logic        valid_q [0:N_ENTRIES-1];
    pd_id_t      pd_q    [0:N_ENTRIES-1];
    logic [63:0] key_q   [0:N_ENTRIES-1];
    logic [63:0] val_q   [0:N_ENTRIES-1];

    wire [IDX_W-1:0] idx = req_key_i[IDX_W-1:0] ^
                           req_key_i[2*IDX_W-1:IDX_W] ^
                           req_key_i[3*IDX_W-1:2*IDX_W];

    wire tag_match = valid_q[idx] && (pd_q[idx] == req_pd_id_i) && (key_q[idx] == req_key_i);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            resp_valid_o <= 1'b0;
            resp_hit_o   <= 1'b0;
            resp_val_o   <= 64'd0;
            for (int i = 0; i < N_ENTRIES; i++) begin
                valid_q[i] <= 1'b0;
                pd_q[i]    <= '0;
                key_q[i]   <= 64'd0;
                val_q[i]   <= 64'd0;
            end
        end else begin
            resp_valid_o <= req_valid_i;
            resp_hit_o   <= 1'b0;
            resp_val_o   <= 64'd0;

            if (req_valid_i) begin
                unique case (req_op_i)
                    2'd0: begin // GET
                        resp_hit_o <= tag_match;
                        resp_val_o <= tag_match ? val_q[idx] : 64'd0;
                    end
                    2'd1: begin // PUT (allowed if slot empty or owned by same tenant)
                        if (!valid_q[idx] || (pd_q[idx] == req_pd_id_i)) begin
                            valid_q[idx] <= 1'b1;
                            pd_q[idx]    <= req_pd_id_i;
                            key_q[idx]   <= req_key_i;
                            val_q[idx]   <= req_val_i;
                            resp_hit_o   <= 1'b1;
                            resp_val_o   <= req_val_i;
                        end
                    end
                    2'd2: begin // DEL (only owner can delete)
                        if (tag_match) begin
                            valid_q[idx] <= 1'b0;
                            resp_hit_o   <= 1'b1;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
