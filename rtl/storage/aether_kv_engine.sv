// =============================================================================
// Subsystem E: Near-Storage Multi-Tenant Hardware KV Index (aether_kv_engine.sv)
//
// Teaching Note (EXP-007 BRAM/LUTRAM Inference Optimization!):
// Keeping `valid_q[N_ENTRIES-1:0]` as a tiny 64-bit reset flip-flop vector while
// placing `{pd_id, key, val}` (132 bits x 64) in a RESET-FREE RAM block lets
// Yosys & Vivado map the KV data table into Distributed LUTRAM / BRAM36 instead
// of 8,448 flip-flops — reclaiming >8,000 FFs in `aether_store_top`!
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

    // Only the 64-bit valid bitmap resets; payload RAM is reset-free for LUTRAM/BRAM!
    logic [N_ENTRIES-1:0] valid_q;
    (* ram_style = "distributed" *) logic [131:0] kv_ram [0:N_ENTRIES-1]; // {pd_id[3:0], key[63:0], val[63:0]}

    initial begin
        for (int i = 0; i < N_ENTRIES; i++) kv_ram[i] = 132'd0;
    end

    wire [IDX_W-1:0] idx = req_key_i[IDX_W-1:0] ^
                           req_key_i[2*IDX_W-1:IDX_W] ^
                           req_key_i[3*IDX_W-1:2*IDX_W];

    wire [131:0] rd_entry = kv_ram[idx];
    wire pd_id_t rd_pd    = rd_entry[131:128];
    wire [63:0]  rd_key   = rd_entry[127:64];
    wire [63:0]  rd_val   = rd_entry[63:0];

    wire tag_match = valid_q[idx] && (rd_pd == req_pd_id_i) && (rd_key == req_key_i);
    wire can_put   = req_valid_i && (req_op_i == 2'd1) && (!valid_q[idx] || (rd_pd == req_pd_id_i));

    // Reset-free RAM write -> infers Xilinx Distributed LUTRAM (RAM64M) cleanly!
    always_ff @(posedge clk) begin
        if (can_put) begin
            kv_ram[idx] <= {req_pd_id_i, req_key_i, req_val_i};
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_q      <= '0;
            resp_valid_o <= 1'b0;
            resp_hit_o   <= 1'b0;
            resp_val_o   <= 64'd0;
        end else begin
            resp_valid_o <= req_valid_i;
            resp_hit_o   <= 1'b0;
            resp_val_o   <= 64'd0;

            if (req_valid_i) begin
                unique case (req_op_i)
                    2'd0: begin // GET
                        resp_hit_o <= tag_match;
                        resp_val_o <= tag_match ? rd_val : 64'd0;
                    end
                    2'd1: begin // PUT
                        if (!valid_q[idx] || (rd_pd == req_pd_id_i)) begin
                            valid_q[idx] <= 1'b1;
                            resp_hit_o   <= 1'b1;
                            resp_val_o   <= req_val_i;
                        end
                    end
                    2'd2: begin // DEL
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
