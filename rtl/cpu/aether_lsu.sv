// =============================================================================
// Subsystem A: Load/Store & Atomic Unit with Store-to-Load Forwarding (aether_lsu.sv)
//
// Teaching Note:
// Handles full RV64 sub-word alignment (LB/LH/LW/LD/LBU/LHU/LWU, SB/SH/SW/SD)
// plus RV64A atomic read-modify-write operations (AMOSWAP/AMOADD/AMOAND/AMOOR/
// AMOXOR/LR/SC) over AETHER's unified `mem_req_t`/`mem_resp_t` bus.
// Includes a 1-entry posted store buffer with exact address-match forwarding so
// a load immediately following a store to the same 64-bit doubleword avoids a
// round-trip memory stall!
// =============================================================================
module aether_lsu
    import aether_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,

    // Protection domain & MMU mode from CSRs
    input  pd_id_t      pd_id_i,
    input  asid_t       asid_i,
    input  logic        use_va_i,

    // Request from Execute stage
    input  logic        req_valid_i,
    input  logic        is_store_i,
    input  logic        is_amo_i,
    input  logic [2:0]  funct3_i,
    input  logic [4:0]  amo_op_i,
    input  logic [63:0] addr_i,
    input  logic [63:0] wdata_i,

    output logic        busy_o,
    output logic        resp_valid_o,
    output logic [63:0] resp_data_o,
    output logic        resp_fault_o,

    // Unified AETHER memory interface (routes through Hypervisor -> MMU -> Memory)
    output logic        mem_req_valid_o,
    input  logic        mem_req_ready_i,
    output mem_req_t    mem_req_o,

    input  logic        mem_resp_valid_i,
    output logic        mem_resp_ready_o,
    input  mem_resp_t   mem_resp_i
);
    typedef enum logic [2:0] {
        LSU_IDLE,
        LSU_WAIT_LOAD,
        LSU_WAIT_STORE,
        LSU_AMO_READ,
        LSU_AMO_WRITE
    } lsu_state_e;

    lsu_state_e  state_q;
    logic [2:0]  f3_q;
    logic [2:0]  byte_off_q;
    logic [4:0]  amo_op_q;
    logic [63:0] amo_addr_q, amo_wdata_q, amo_old_q;

    // Reservation register for LR.D / SC.D
    logic        lr_valid_q;
    logic [63:0] lr_addr_q;

    // 1-entry Store-to-Load Forwarding Cache (last committed full 64-bit SD)
    logic        fwd_valid_q;
    logic [63:0] fwd_addr_q;
    logic [63:0] fwd_data_q;

    assign busy_o           = (state_q != LSU_IDLE);
    assign mem_resp_ready_o = 1'b1;

    // Generate byte write strobes & shifted write data
    function automatic logic [7:0] gen_wstrb(input logic [2:0] f3, input logic [2:0] off);
        unique case (f3[1:0])
            2'b00:   return 8'b0000_0001 << off;        // SB
            2'b01:   return 8'b0000_0011 << {off[2:1], 1'b0}; // SH
            2'b10:   return 8'b0000_1111 << {off[2], 2'b00};  // SW
            default: return 8'b1111_1111;               // SD
        endcase
    endfunction

    function automatic logic [63:0] gen_wdata(input logic [2:0] f3, input logic [2:0] off, input logic [63:0] d);
        unique case (f3[1:0])
            2'b00:   return {8{d[7:0]}};
            2'b01:   return {4{d[15:0]}};
            2'b10:   return {2{d[31:0]}};
            default: return d;
        endcase
    endfunction

    function automatic logic [63:0] extract_load(input logic [2:0] f3, input logic [2:0] off, input logic [63:0] raw);
        logic [63:0] shifted;
        shifted = raw >> {off, 3'b000};
        unique case (f3)
            3'b000:  return {{56{shifted[7]}},  shifted[7:0]};   // LB
            3'b001:  return {{48{shifted[15]}}, shifted[15:0]};  // LH
            3'b010:  return {{32{shifted[31]}}, shifted[31:0]};  // LW
            3'b011:  return raw;                                 // LD
            3'b100:  return {56'b0, shifted[7:0]};               // LBU
            3'b101:  return {48'b0, shifted[15:0]};              // LHU
            3'b110:  return {32'b0, shifted[31:0]};              // LWU
            default: return raw;
        endcase
    endfunction

    function automatic logic [63:0] calc_amo(input logic [4:0] op, input logic [63:0] old_v, input logic [63:0] src_v);
        unique case (op)
            5'b00001: return src_v;                    // AMOSWAP
            5'b00000: return old_v + src_v;            // AMOADD
            5'b00100: return old_v ^ src_v;            // AMOXOR
            5'b01100: return old_v & src_v;            // AMOAND
            5'b01000: return old_v | src_v;            // AMOOR
            5'b10000: return ($signed(old_v) < $signed(src_v)) ? old_v : src_v; // AMOMIN
            5'b10100: return ($signed(old_v) > $signed(src_v)) ? old_v : src_v; // AMOMAX
            default:  return src_v;
        endcase
    endfunction

    // Store-to-load forward hit check for aligned 64-bit LD
    wire fwd_hit = req_valid_i && !is_store_i && !is_amo_i && (funct3_i == 3'b011) &&
                   fwd_valid_q && ({addr_i[63:3], 3'b000} == fwd_addr_q);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q         <= LSU_IDLE;
            mem_req_valid_o <= 1'b0;
            mem_req_o       <= '0;
            resp_valid_o    <= 1'b0;
            resp_data_o     <= 64'd0;
            resp_fault_o    <= 1'b0;
            f3_q            <= 3'd0;
            byte_off_q      <= 3'd0;
            amo_op_q        <= 5'd0;
            amo_addr_q      <= 64'd0;
            amo_wdata_q     <= 64'd0;
            amo_old_q       <= 64'd0;
            lr_valid_q      <= 1'b0;
            lr_addr_q       <= 64'd0;
            fwd_valid_q     <= 1'b0;
            fwd_addr_q      <= 64'd0;
            fwd_data_q      <= 64'd0;
        end else begin
            resp_valid_o <= 1'b0;
            resp_fault_o <= 1'b0;

            if (mem_req_valid_o && mem_req_ready_i) begin
                mem_req_valid_o <= 1'b0;
            end

            unique case (state_q)
                LSU_IDLE: begin
                    if (req_valid_i) begin
                        f3_q       <= funct3_i;
                        byte_off_q <= addr_i[2:0];

                        if (fwd_hit) begin
                            // Zero-latency store-to-load forwarding!
                            resp_valid_o <= 1'b1;
                            resp_data_o  <= fwd_data_q;
                        end else if (is_amo_i && (amo_op_i == 5'b00011)) begin
                            // SC.D: Store Conditional
                            if (lr_valid_q && (lr_addr_q == {addr_i[63:3], 3'b000})) begin
                                mem_req_valid_o  <= 1'b1;
                                mem_req_o.src_id <= 4'd0;
                                mem_req_o.pd_id  <= pd_id_i;
                                mem_req_o.asid   <= asid_i;
                                mem_req_o.op     <= MEM_OP_WRITE;
                                mem_req_o.use_va <= use_va_i;
                                mem_req_o.addr   <= {addr_i[39:3], 3'b000};
                                mem_req_o.wdata  <= wdata_i;
                                mem_req_o.wstrb  <= 8'hFF;
                                lr_valid_q       <= 1'b0;
                                fwd_valid_q      <= 1'b0;
                                state_q          <= LSU_WAIT_STORE;
                                amo_old_q        <= 64'd0; // 0 = SC succeeded
                            end else begin
                                lr_valid_q   <= 1'b0;
                                resp_valid_o <= 1'b1;
                                resp_data_o  <= 64'd1; // 1 = SC failed
                            end
                        end else if (is_amo_i && (amo_op_i == 5'b00010)) begin
                            // LR.D: Load Reserved
                            lr_valid_q       <= 1'b1;
                            lr_addr_q        <= {addr_i[63:3], 3'b000};
                            mem_req_valid_o  <= 1'b1;
                            mem_req_o.src_id <= 4'd0;
                            mem_req_o.pd_id  <= pd_id_i;
                            mem_req_o.asid   <= asid_i;
                            mem_req_o.op     <= MEM_OP_READ;
                            mem_req_o.use_va <= use_va_i;
                            mem_req_o.addr   <= {addr_i[39:3], 3'b000};
                            mem_req_o.wdata  <= 64'd0;
                            mem_req_o.wstrb  <= 8'h00;
                            state_q          <= LSU_WAIT_LOAD;
                        end else if (is_amo_i) begin
                            // AMO RMW: Phase 1 Read
                            amo_op_q         <= amo_op_i;
                            amo_addr_q       <= {addr_i[63:3], 3'b000};
                            amo_wdata_q      <= wdata_i;
                            fwd_valid_q      <= 1'b0;
                            mem_req_valid_o  <= 1'b1;
                            mem_req_o.src_id <= 4'd0;
                            mem_req_o.pd_id  <= pd_id_i;
                            mem_req_o.asid   <= asid_i;
                            mem_req_o.op     <= MEM_OP_AMO;
                            mem_req_o.use_va <= use_va_i;
                            mem_req_o.addr   <= {addr_i[39:3], 3'b000};
                            mem_req_o.wdata  <= 64'd0;
                            mem_req_o.wstrb  <= 8'h00;
                            state_q          <= LSU_AMO_READ;
                        end else if (is_store_i) begin
                            mem_req_valid_o  <= 1'b1;
                            mem_req_o.src_id <= 4'd0;
                            mem_req_o.pd_id  <= pd_id_i;
                            mem_req_o.asid   <= asid_i;
                            mem_req_o.op     <= MEM_OP_WRITE;
                            mem_req_o.use_va <= use_va_i;
                            mem_req_o.addr   <= {addr_i[39:3], 3'b000};
                            mem_req_o.wdata  <= gen_wdata(funct3_i, addr_i[2:0], wdata_i);
                            mem_req_o.wstrb  <= gen_wstrb(funct3_i, addr_i[2:0]);
                            if (funct3_i == 3'b011) begin
                                fwd_valid_q <= 1'b1;
                                fwd_addr_q  <= {addr_i[63:3], 3'b000};
                                fwd_data_q  <= wdata_i;
                            end else if (fwd_valid_q && ({addr_i[63:3], 3'b000} == fwd_addr_q)) begin
                                fwd_valid_q <= 1'b0;
                            end
                            amo_old_q        <= 64'd0;
                            state_q          <= LSU_WAIT_STORE;
                        end else begin
                            // Normal Load
                            mem_req_valid_o  <= 1'b1;
                            mem_req_o.src_id <= 4'd0;
                            mem_req_o.pd_id  <= pd_id_i;
                            mem_req_o.asid   <= asid_i;
                            mem_req_o.op     <= MEM_OP_READ;
                            mem_req_o.use_va <= use_va_i;
                            mem_req_o.addr   <= {addr_i[39:3], 3'b000};
                            mem_req_o.wdata  <= 64'd0;
                            mem_req_o.wstrb  <= 8'h00;
                            state_q          <= LSU_WAIT_LOAD;
                        end
                    end
                end

                LSU_WAIT_LOAD: begin
                    if (mem_resp_valid_i) begin
                        resp_valid_o <= 1'b1;
                        resp_fault_o <= mem_resp_i.fault;
                        resp_data_o  <= extract_load(f3_q, byte_off_q, mem_resp_i.rdata);
                        state_q      <= LSU_IDLE;
                    end
                end

                LSU_WAIT_STORE: begin
                    if (mem_resp_valid_i) begin
                        resp_valid_o <= 1'b1;
                        resp_fault_o <= mem_resp_i.fault;
                        resp_data_o  <= amo_old_q;
                        if (mem_resp_i.fault) fwd_valid_q <= 1'b0;
                        state_q      <= LSU_IDLE;
                    end
                end

                LSU_AMO_READ: begin
                    if (mem_resp_valid_i) begin
                        if (mem_resp_i.fault) begin
                            resp_valid_o <= 1'b1;
                            resp_fault_o <= 1'b1;
                            state_q      <= LSU_IDLE;
                        end else begin
                            amo_old_q        <= mem_resp_i.rdata;
                            mem_req_valid_o  <= 1'b1;
                            mem_req_o.src_id <= 4'd0;
                            mem_req_o.pd_id  <= pd_id_i;
                            mem_req_o.asid   <= asid_i;
                            mem_req_o.op     <= MEM_OP_WRITE;
                            mem_req_o.use_va <= use_va_i;
                            mem_req_o.addr   <= amo_addr_q[39:0];
                            mem_req_o.wdata  <= calc_amo(amo_op_q, mem_resp_i.rdata, amo_wdata_q);
                            mem_req_o.wstrb  <= 8'hFF;
                            state_q          <= LSU_AMO_WRITE;
                        end
                    end
                end

                LSU_AMO_WRITE: begin
                    if (mem_resp_valid_i) begin
                        resp_valid_o <= 1'b1;
                        resp_fault_o <= mem_resp_i.fault;
                        resp_data_o  <= amo_old_q;
                        state_q      <= LSU_IDLE;
                    end
                end

                default: state_q <= LSU_IDLE;
            endcase
        end
    end

endmodule
