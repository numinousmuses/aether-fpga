// =============================================================================
// Subsystem F: Autonomous 3-Level RISC-V Sv39 Hardware Page Table Walker (aether_ptw.sv)
//
// Teaching Note:
// On a TLB miss, software-managed FPGA IOMMUs stall the accelerator for 5–20 µs
// waiting for a host CPU interrupt. `aether_ptw` walks standard RISC-V Sv39
// 64-bit Page Table Entries (PTEs) autonomously in hardware:
//   - Level 2: PTE addr = {root_ppn, va[38:30], 3'b000} -> 1 GiB leaf or pointer
//   - Level 1: PTE addr = {pte.ppn,  va[29:21], 3'b000} -> 2 MiB leaf or pointer
//   - Level 0: PTE addr = {pte.ppn,  va[20:12], 3'b000} -> 4 KiB leaf
//
// Sv39 64-bit PTE bit layout (RISC-V Privileged Spec §4.4):
//   [0]=V, [1]=R, [2]=W, [3]=X, [4]=U, [5]=G, [6]=A, [7]=D, [53:10]=PPN
// =============================================================================
module aether_ptw
    import aether_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,

    // Walk Request from TLB Miss
    input  logic        walk_req_valid_i,
    output logic        walk_req_ready_o,
    input  pd_id_t      walk_pd_id_i,
    input  asid_t       walk_asid_i,
    input  logic [27:0] walk_root_ppn_i,
    input  logic [38:0] walk_va_i,

    // Physical Memory Read Port for Page Table Fetches
    output logic        pt_mem_req_valid_o,
    input  logic        pt_mem_req_ready_i,
    output logic [39:0] pt_mem_req_addr_o,
    input  logic        pt_mem_resp_valid_i,
    input  logic [63:0] pt_mem_resp_data_i,

    // Walk Result / TLB Refill Output
    output logic        walk_done_valid_o,
    output logic        walk_fault_o,
    output pd_id_t      walk_done_pd_id_o,
    output asid_t       walk_done_asid_o,
    output logic [26:0] walk_done_vpn_o,
    output logic [1:0]  walk_done_pg_lvl_o,
    output logic [27:0] walk_done_ppn_o,
    output logic        walk_done_r_o,
    output logic        walk_done_w_o,
    output logic        walk_done_x_o,
    output logic        walk_done_g_o
);
    typedef enum logic [1:0] {
        PTW_IDLE,
        PTW_ISSUE_READ,
        PTW_WAIT_PTE
    } ptw_state_e;

    ptw_state_e  state_q;
    pd_id_t      pd_q;
    asid_t       asid_q;
    logic [38:0] va_q;
    logic [27:0] cur_ppn_q;
    logic [1:0]  lvl_q; // 2 -> 1 -> 0

    assign walk_req_ready_o   = (state_q == PTW_IDLE);
    assign pt_mem_req_valid_o = (state_q == PTW_ISSUE_READ);

    // Select 9-bit VPN index for current Sv39 level
    wire [8:0] cur_vpn_idx = (lvl_q == 2'd2) ? va_q[38:30] :
                             (lvl_q == 2'd1) ? va_q[29:21] : va_q[20:12];
    assign pt_mem_req_addr_o = {cur_ppn_q, cur_vpn_idx, 3'b000};

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q            <= PTW_IDLE;
            pd_q               <= '0;
            asid_q             <= '0;
            va_q               <= '0;
            cur_ppn_q          <= '0;
            lvl_q              <= 2'd2;
            walk_done_valid_o  <= 1'b0;
            walk_fault_o       <= 1'b0;
            walk_done_pd_id_o  <= '0;
            walk_done_asid_o   <= '0;
            walk_done_vpn_o    <= '0;
            walk_done_pg_lvl_o <= 2'd0;
            walk_done_ppn_o    <= '0;
            walk_done_r_o      <= 1'b0;
            walk_done_w_o      <= 1'b0;
            walk_done_x_o      <= 1'b0;
            walk_done_g_o      <= 1'b0;
        end else begin
            walk_done_valid_o <= 1'b0;
            walk_fault_o      <= 1'b0;

            unique case (state_q)
                PTW_IDLE: begin
                    if (walk_req_valid_i) begin
                        pd_q      <= walk_pd_id_i;
                        asid_q    <= walk_asid_i;
                        va_q      <= walk_va_i;
                        cur_ppn_q <= walk_root_ppn_i;
                        lvl_q     <= 2'd2;
                        state_q   <= PTW_ISSUE_READ;
                    end
                end

                PTW_ISSUE_READ: begin
                    if (pt_mem_req_ready_i) begin
                        state_q <= PTW_WAIT_PTE;
                    end
                end

                PTW_WAIT_PTE: begin
                    if (pt_mem_resp_valid_i) begin
                        logic        pte_v, pte_r, pte_w, pte_x, pte_g;
                        logic [27:0] pte_ppn;
                        logic        is_leaf, invalid_enc;
                        pte_v   = pt_mem_resp_data_i[0];
                        pte_r   = pt_mem_resp_data_i[1];
                        pte_w   = pt_mem_resp_data_i[2];
                        pte_x   = pt_mem_resp_data_i[3];
                        pte_g   = pt_mem_resp_data_i[5];
                        pte_ppn = pt_mem_resp_data_i[37:10];
                        is_leaf = pte_r || pte_x;
                        invalid_enc = !pte_v || (!pte_r && pte_w);

                        if (invalid_enc) begin
                            walk_done_valid_o <= 1'b1;
                            walk_fault_o      <= 1'b1;
                            walk_done_pd_id_o <= pd_q;
                            walk_done_asid_o  <= asid_q;
                            walk_done_vpn_o   <= va_q[38:12];
                            state_q           <= PTW_IDLE;
                        end else if (is_leaf) begin
                            // Check superpage alignment per Sv39 spec
                            logic misaligned;
                            misaligned = ((lvl_q == 2'd2) && (pte_ppn[17:0] != 18'd0)) ||
                                         ((lvl_q == 2'd1) && (pte_ppn[8:0]  != 9'd0));
                            walk_done_valid_o  <= 1'b1;
                            walk_fault_o       <= misaligned;
                            walk_done_pd_id_o  <= pd_q;
                            walk_done_asid_o   <= asid_q;
                            walk_done_vpn_o    <= va_q[38:12];
                            walk_done_pg_lvl_o <= lvl_q;
                            walk_done_ppn_o    <= pte_ppn;
                            walk_done_r_o      <= pte_r;
                            walk_done_w_o      <= pte_w;
                            walk_done_x_o      <= pte_x;
                            walk_done_g_o      <= pte_g;
                            state_q            <= PTW_IDLE;
                        end else if (lvl_q == 2'd0) begin
                            // Non-leaf at level 0 is a page fault
                            walk_done_valid_o <= 1'b1;
                            walk_fault_o      <= 1'b1;
                            state_q           <= PTW_IDLE;
                        end else begin
                            // Descend to next Sv39 table level
                            cur_ppn_q <= pte_ppn;
                            lvl_q     <= lvl_q - 2'd1;
                            state_q   <= PTW_ISSUE_READ;
                        end
                    end
                end

                default: state_q <= PTW_IDLE;
            endcase
        end
    end

endmodule
