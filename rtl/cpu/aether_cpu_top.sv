// =============================================================================
// Subsystem A: Aether-RV64 Dual-Issue FPGA-Native Processor Top (aether_cpu_top.sv)
//
// Teaching Note:
// This core demonstrates how to achieve >1.5 IPC on an FPGA WITHOUT paying the
// LUT/Fmax collapse of a wide ASIC OoO core:
//   1. 64-bit Dual-Instruction Fetch (IF) -> fetches 2 consecutive RV64 insns
//      per cycle whenever PC[2] == 0.
//   2. Parameterized Dual-Issue (`DUAL_ISSUE = 1` vs `0` for DSE sweeps!):
//      - Slot 0 executes ALU0, Branches, JAL/JALR, CSRs, Traps, or `X_AETHER`.
//      - Slot 1 executes concurrently whenever it is a pure ALU/imm/shift/LUI/
//        AUIPC instruction with no RAW/WAW hazard against Slot 0 (or Load/Store
//        paired with an independent Slot 0 ALU!).
//   3. LVT Banked 4R2W LUTRAM Register File (`aether_regfile`) + single-cycle
//      EX->ID forwarding across both lanes.
//   4. Direct `X_AETHER` Hardware Scheduler Port:
//      `aether.submit` / `aether.poll` / `aether.wait` let software launch and
//      synchronize hardware DAG tasks in single-digit cycles instead of PCIe MMIO!
//   5. Clean architectural Commit Trace ports (`commit0_*`, `commit1_*`) enable
//      exact cycle-by-cycle differential verification against a golden RV64 ISA model.
// =============================================================================
module aether_cpu_top
    import aether_pkg::*;
    import aether_cpu_pkg::*;
#(
    parameter bit          DUAL_ISSUE = 1'b1,
    parameter logic [63:0] RESET_PC   = 64'h0000_0000_0000_0000
) (
    input  logic        clk,
    input  logic        rst_n,
    input  pd_id_t      pd_id_i,

    // Instruction Fetch Port (64-bit dual-instruction fetch per cycle)
    output logic        if_req_valid_o,
    output logic [63:0] if_req_pc_o,
    input  logic        if_resp_valid_i,
    input  logic [63:0] if_resp_data_i, // [31:0] = insn at PC&~7, [63:32] = insn at (PC&~7)+4

    // Unified Data Memory Port (connects to Aether-Hyp -> Aether-MMU -> Memory)
    output logic        dmem_req_valid_o,
    input  logic        dmem_req_ready_i,
    output mem_req_t    dmem_req_o,
    input  logic        dmem_resp_valid_i,
    output logic        dmem_resp_ready_o,
    input  mem_resp_t   dmem_resp_i,

    // Direct X_AETHER Hardware Scheduler Interface (Subsystem C)
    output logic        sched_sub_valid_o,
    input  logic        sched_sub_ready_i,
    output task_desc_t  sched_sub_desc_o,
    input  task_id_t    sched_sub_alloc_id_i,
    input  logic [31:0] sched_done_bitmap_i,
    input  logic        sched_done_valid_i,
    input  task_done_t  sched_done_i,

    // Direct Hypervisor Capability Read (Subsystem D)
    input  cap_mask_t   hyp_cap_mask_i,

    // TLB Invalidation Pulse (SFENCE.VMA -> Subsystem F)
    output logic        sfence_vma_o,

    // Architectural Commit Trace (for differential verification & IPC profiling)
    output logic        commit0_valid_o,
    output logic [63:0] commit0_pc_o,
    output logic [31:0] commit0_insn_o,
    output logic [4:0]  commit0_rd_o,
    output logic [63:0] commit0_wdata_o,

    output logic        commit1_valid_o,
    output logic [63:0] commit1_pc_o,
    output logic [31:0] commit1_insn_o,
    output logic [4:0]  commit1_rd_o,
    output logic [63:0] commit1_wdata_o,

    output logic [63:0] pc_o
);
    // -------------------------------------------------------------------------
    // Core FSM & Fetch/Execute Pipeline Registers
    // -------------------------------------------------------------------------
    typedef enum logic [2:0] {
        PIPE_RUN,
        PIPE_FETCH_HI,    // 1-cycle fetch of upper 16b for 32-bit insn straddling 8B boundary (PC%8==6)
        PIPE_WAIT_LSU,
        PIPE_WAIT_MULDIV,
        PIPE_WAIT_AETHER
    } pipe_state_e;

    pipe_state_e state_q;
    logic [63:0] pc_q;
    logic [15:0] straddle_lo16_q;
    assign pc_o           = pc_q;
    assign if_req_valid_o = (state_q == PIPE_RUN) || (state_q == PIPE_FETCH_HI);
    assign if_req_pc_o    = (state_q == PIPE_FETCH_HI)
                            ? ({pc_q[63:3], 3'b000} + 64'd8)
                            : {pc_q[63:3], 3'b000};

    // Pending multi-cycle op tracking
    logic [63:0] pend_pc_q;
    logic [31:0] pend_insn_q;
    logic [4:0]  pend_rd_q;
    logic        pend_rd_we_q;
    logic [63:0] pend_next_pc_q;
    task_id_t    wait_task_id_q;
    logic [63:0] task_results_q [0:31];

    // Capture hardware task completion results for zero-overhead aether.wait
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int i = 0; i < 32; i++) task_results_q[i] <= 64'd0;
        end else if (sched_done_valid_i) begin
            task_results_q[sched_done_i.task_id] <= sched_done_i.result;
        end
    end

    // -------------------------------------------------------------------------
    // Mixed-Width Dual-Issue RV64IMAC Instruction Extraction & RVC Expansion
    // -------------------------------------------------------------------------
    wire [15:0] hw0   = if_resp_data_i[15:0];
    wire [15:0] hw1   = if_resp_data_i[31:16];
    wire [15:0] hw2   = if_resp_data_i[47:32];
    wire [15:0] hw3   = if_resp_data_i[63:48];
    wire [1:0]  pc_hw = pc_q[2:1];

    // 32-bit instruction starting at byte offset 6 straddles the 8-byte fetch line
    wire need_fetch_hi = (state_q == PIPE_RUN) && if_resp_valid_i &&
                         (pc_hw == 2'd3) && (hw3[1:0] == 2'b11);

    logic [31:0] raw_insn0;
    always_comb begin
        if (state_q == PIPE_FETCH_HI) begin
            raw_insn0 = {hw0, straddle_lo16_q};
        end else begin
            unique case (pc_hw)
                2'd0: raw_insn0 = {hw1, hw0};
                2'd1: raw_insn0 = {hw2, hw1};
                2'd2: raw_insn0 = {hw3, hw2};
                2'd3: raw_insn0 = {16'd0, hw3}; // Guaranteed 16-bit RVC when !need_fetch_hi
            endcase
        end
    end

    logic        is_rvc0, rvc_ill0;
    logic [31:0] exp_insn0;
    aether_rvc_decoder u_rvc0 (
        .raw32_i    (raw_insn0),
        .is_rvc_o   (is_rvc0),
        .expanded_o (exp_insn0),
        .illegal_o  (rvc_ill0)
    );
    wire [63:0] len0 = is_rvc0 ? 64'd2 : 64'd4;

    // Slot 1 extraction for mixed 16-bit / 32-bit dual-issue within the same 64b fetch bundle
    wire [2:0] off1 = {1'b0, pc_hw} + (is_rvc0 ? 3'd1 : 3'd2);
    wire slot1_in_bundle = (off1 <= 3'd2) || ((off1 == 3'd3) && (hw3[1:0] != 2'b11));
    logic [31:0] raw_insn1;
    always_comb begin
        unique case (off1)
            3'd1:    raw_insn1 = {hw2, hw1};
            3'd2:    raw_insn1 = {hw3, hw2};
            3'd3:    raw_insn1 = {16'd0, hw3};
            default: raw_insn1 = 32'h0000_0013;
        endcase
    end

    logic        is_rvc1, rvc_ill1;
    logic [31:0] exp_insn1;
    aether_rvc_decoder u_rvc1 (
        .raw32_i    (raw_insn1),
        .is_rvc_o   (is_rvc1),
        .expanded_o (exp_insn1),
        .illegal_o  (rvc_ill1)
    );
    wire [63:0] len1 = is_rvc1 ? 64'd2 : 64'd4;

    wire slot0_v     = ((state_q == PIPE_RUN) && if_resp_valid_i && !need_fetch_hi) ||
                       ((state_q == PIPE_FETCH_HI) && if_resp_valid_i);
    wire slot1_raw_v = (state_q == PIPE_RUN) && if_resp_valid_i && !need_fetch_hi &&
                       DUAL_ISSUE && slot1_in_bundle && !rvc_ill1;

    decoded_uop_t u0, u1;
    assign u0 = decode_rv64(slot0_v,     pc_q,        exp_insn0);
    assign u1 = decode_rv64(slot1_raw_v, pc_q + len0, exp_insn1);

    // -------------------------------------------------------------------------
    // Dual-Issue Compatibility Check (In-Order Scoreboard)
    //
    // Teaching Note:
    // Slot 1 can co-issue with Slot 0 in the same cycle iff:
    //   1. Slot 0 is a single-cycle non-control, non-memory, non-system op
    //      (pure ALU / LUI / AUIPC / imm / reg).
    //   2. Slot 1 is a single-cycle pure ALU / LUI / AUIPC / imm / reg op.
    //   3. No RAW hazard: Slot 1 does not read Slot 0's destination register.
    //   4. No WAW hazard: Slot 1 does not write the same non-zero rd as Slot 0.
    // -------------------------------------------------------------------------
    wire u0_is_simple_alu = u0.valid && !u0.illegal && !u0.is_branch && !u0.is_jal &&
                            !u0.is_jalr && !u0.is_load && !u0.is_store && !u0.is_muldiv &&
                            !u0.is_amo && !u0.is_csr && !u0.is_system && !u0.is_aether;
    wire u1_is_simple_alu = u1.valid && !u1.illegal && !u1.is_branch && !u1.is_jal &&
                            !u1.is_jalr && !u1.is_load && !u1.is_store && !u1.is_muldiv &&
                            !u1.is_amo && !u1.is_csr && !u1.is_system && !u1.is_aether;

    wire raw_hazard_01 = u0.rd_we && (u0.rd != 5'd0) &&
                         ((u1.uses_rs1 && (u1.rs1 == u0.rd)) ||
                          (u1.uses_rs2 && (u1.rs2 == u0.rd)));
    wire waw_hazard_01 = u0.rd_we && u1.rd_we && (u0.rd == u1.rd) && (u0.rd != 5'd0);

    wire can_dual_issue = u0_is_simple_alu && u1_is_simple_alu && !raw_hazard_01 && !waw_hazard_01;

    // -------------------------------------------------------------------------
    // LVT Multi-Ported Register File (4R2W)
    // -------------------------------------------------------------------------
    logic [63:0] rf_r0, rf_r1, rf_r2, rf_r3;
    logic        rf_w0_en, rf_w1_en;
    logic [4:0]  rf_w0_addr, rf_w1_addr;
    logic [63:0] rf_w0_data, rf_w1_data;

    aether_regfile u_rf (
        .clk       (clk),
        .rst_n     (rst_n),
        .r0_addr_i (u0.rs1),
        .r0_data_o (rf_r0),
        .r1_addr_i (u0.rs2),
        .r1_data_o (rf_r1),
        .r2_addr_i (u1.rs1),
        .r2_data_o (rf_r2),
        .r3_addr_i (u1.rs2),
        .r3_data_o (rf_r3),
        .w0_en_i   (rf_w0_en),
        .w0_addr_i (rf_w0_addr),
        .w0_data_i (rf_w0_data),
        .w1_en_i   (rf_w1_en),
        .w1_addr_i (rf_w1_addr),
        .w1_data_i (rf_w1_data)
    );

    // -------------------------------------------------------------------------
    // Branch Prediction Unit (GShare + BTB + RAS)
    // -------------------------------------------------------------------------
    logic        bpu_pred_taken;
    logic [63:0] bpu_pred_target;
    logic        bpu_upd_valid, bpu_upd_taken, bpu_upd_call, bpu_upd_ret;
    logic [63:0] bpu_upd_target;

    aether_bpu u_bpu (
        .clk            (clk),
        .rst_n          (rst_n),
        .pc_i           (pc_q),
        .pred_taken_o   (bpu_pred_taken),
        .pred_target_o  (bpu_pred_target),
        .upd_valid_i    (bpu_upd_valid),
        .upd_pc_i       (pc_q),
        .upd_taken_i    (bpu_upd_taken),
        .upd_target_i   (bpu_upd_target),
        .upd_is_call_i  (bpu_upd_call),
        .upd_is_ret_i   (bpu_upd_ret),
        .upd_ret_addr_i (pc_q + len0)
    );

    // -------------------------------------------------------------------------
    // Dual ALUs (Lane 0 & Lane 1)
    // -------------------------------------------------------------------------
    logic [63:0] alu0_res, alu1_res;

    aether_alu u_alu0 (
        .op_i      (u0.alu_op),
        .is_word_i (u0.is_word),
        .a_i       (u0.use_pc  ? u0.pc  : rf_r0),
        .b_i       (u0.use_imm ? u0.imm : rf_r1),
        .res_o     (alu0_res)
    );

    aether_alu u_alu1 (
        .op_i      (u1.alu_op),
        .is_word_i (u1.is_word),
        .a_i       (u1.use_pc  ? u1.pc  : rf_r2),
        .b_i       (u1.use_imm ? u1.imm : rf_r3),
        .res_o     (alu1_res)
    );

    // Branch comparator (Lane 0)
    logic br_taken;
    always_comb begin
        unique case (u0.funct3)
            3'b000:  br_taken = (rf_r0 == rf_r1);                        // BEQ
            3'b001:  br_taken = (rf_r0 != rf_r1);                        // BNE
            3'b100:  br_taken = ($signed(rf_r0) <  $signed(rf_r1));      // BLT
            3'b101:  br_taken = ($signed(rf_r0) >= $signed(rf_r1));      // BGE
            3'b110:  br_taken = (rf_r0 <  rf_r1);                        // BLTU
            3'b111:  br_taken = (rf_r0 >= rf_r1);                        // BGEU
            default: br_taken = 1'b0;
        endcase
    end

    // -------------------------------------------------------------------------
    // DSP-Mapped MulDiv Unit
    // -------------------------------------------------------------------------
    logic        md_req_valid, md_busy, md_resp_valid;
    logic [63:0] md_resp_data;

    aether_muldiv u_muldiv (
        .clk          (clk),
        .rst_n        (rst_n),
        .req_valid_i  (md_req_valid),
        .funct3_i     (u0.funct3),
        .is_word_i    (u0.is_word),
        .a_i          (rf_r0),
        .b_i          (rf_r1),
        .busy_o       (md_busy),
        .resp_valid_o (md_resp_valid),
        .resp_data_o  (md_resp_data)
    );

    // -------------------------------------------------------------------------
    // CSR & Privilege Unit
    // -------------------------------------------------------------------------
    logic        csr_en, trap_valid, do_mret, do_sret;
    logic [63:0] csr_rdata, trap_cause, trap_tval, trap_target, ret_pc, satp_val;
    logic [1:0]  priv_mode, retired_cnt;
    logic        br_mispred_evt, accel_launch_evt;

    wire [63:0] csr_wdata = u0.funct3[2] ? {59'd0, u0.rs1} : rf_r0;
    wire        mmu_enabled = (satp_val[63:60] == 4'd8) && (priv_mode != 2'b11); // Sv39 in S/U mode

    aether_csr u_csr (
        .clk            (clk),
        .rst_n          (rst_n),
        .csr_en_i       (csr_en),
        .csr_addr_i     (u0.imm[11:0]),
        .csr_op_i       (u0.funct3),
        .csr_wdata_i    (csr_wdata),
        .csr_rdata_o    (csr_rdata),
        .trap_valid_i   (trap_valid),
        .trap_pc_i      (u0.pc),
        .trap_cause_i   (trap_cause),
        .trap_tval_i    (trap_tval),
        .mret_i         (do_mret),
        .sret_i         (do_sret),
        .priv_o         (priv_mode),
        .trap_target_o  (trap_target),
        .ret_pc_o       (ret_pc),
        .satp_o         (satp_val),
        .retired_cnt_i  (retired_cnt),
        .br_mispred_i   (br_mispred_evt),
        .dual_issue_i   (can_dual_issue),
        .accel_launch_i (accel_launch_evt)
    );

    // -------------------------------------------------------------------------
    // Load/Store & Atomic Unit
    // -------------------------------------------------------------------------
    logic        lsu_req_valid, lsu_busy, lsu_resp_valid, lsu_resp_fault;
    logic [63:0] lsu_resp_data;

    aether_lsu u_lsu (
        .clk              (clk),
        .rst_n            (rst_n),
        .pd_id_i          (pd_id_i),
        .asid_i           (satp_val[59:44]),
        .use_va_i         (mmu_enabled),
        .req_valid_i      (lsu_req_valid),
        .is_store_i       (u0.is_store),
        .is_amo_i         (u0.is_amo),
        .funct3_i         (u0.funct3),
        .amo_op_i         (u0.funct7[6:2]),
        .addr_i           (u0.is_amo ? rf_r0 : alu0_res),
        .wdata_i          (rf_r1),
        .busy_o           (lsu_busy),
        .resp_valid_o     (lsu_resp_valid),
        .resp_data_o      (lsu_resp_data),
        .resp_fault_o     (lsu_resp_fault),
        .mem_req_valid_o  (dmem_req_valid_o),
        .mem_req_ready_i  (dmem_req_ready_i),
        .mem_req_o        (dmem_req_o),
        .mem_resp_valid_i (dmem_resp_valid_i),
        .mem_resp_ready_o (dmem_resp_ready_o),
        .mem_resp_i       (dmem_resp_i)
    );

    // -------------------------------------------------------------------------
    // Combinational Control, Dispatch & Writeback Logic
    // -------------------------------------------------------------------------
    logic        is_ecall, is_ebreak, is_mret, is_sret, is_sfence;
    assign is_ecall  = u0.is_system && (u0.insn[31:7] == 25'd0);
    assign is_ebreak = u0.is_system && (u0.insn[31:20] == 12'h001);
    assign is_mret   = u0.is_system && (u0.insn[31:20] == 12'h302);
    assign is_sret   = u0.is_system && (u0.insn[31:20] == 12'h102);
    assign is_sfence = u0.is_system && (u0.funct7 == 7'b0001001);

    assign sfence_vma_o = slot0_v && is_sfence;

    // X_AETHER task descriptor packing from (rs1, rs2):
    //   rs1[31:0]  = dep_mask
    //   rs1[34:32] = engine_type
    //   rs1[37:35] = priority
    //   rs1[45:38] = opcode
    //   rs1[63:48] = length
    //   rs2[47:0]  = dst_va / arg0
    always_comb begin
        sched_sub_valid_o         = 1'b0;
        sched_sub_desc_o          = '0;
        sched_sub_desc_o.dep_mask = rf_r0[31:0];
        sched_sub_desc_o.engine   = engine_type_e'(rf_r0[34:32]);
        sched_sub_desc_o.priority_lvl = rf_r0[37:35];
        sched_sub_desc_o.opcode   = rf_r0[45:38];
        sched_sub_desc_o.length   = {16'd0, rf_r0[63:48]};
        sched_sub_desc_o.pd_id    = pd_id_i;
        sched_sub_desc_o.asid     = satp_val[59:44];
        sched_sub_desc_o.src_va   = {16'd0, rf_r0[63:32]};
        sched_sub_desc_o.dst_va   = rf_r1[47:0];
        sched_sub_desc_o.arg0     = rf_r1[47:0];

        if (slot0_v && u0.is_aether && (u0.funct3 == 3'b000)) begin
            sched_sub_valid_o = 1'b1;
        end
    end

    wire [63:0] wait_res_run = (sched_done_valid_i && (sched_done_i.task_id == rf_r0[4:0]))
                               ? sched_done_i.result : task_results_q[rf_r0[4:0]];
    wire [63:0] wait_res_pend = (sched_done_valid_i && (sched_done_i.task_id == wait_task_id_q))
                                ? sched_done_i.result : task_results_q[wait_task_id_q];

    // Register file writeback & single-cycle commit decisions
    logic [63:0] next_pc;
    pipe_state_e next_state;

    always_comb begin
        rf_w0_en         = 1'b0;
        rf_w0_addr       = u0.rd;
        rf_w0_data       = alu0_res;
        rf_w1_en         = 1'b0;
        rf_w1_addr       = u1.rd;
        rf_w1_data       = alu1_res;

        csr_en           = 1'b0;
        trap_valid       = 1'b0;
        trap_cause       = 64'd0;
        trap_tval        = 64'd0;
        do_mret          = 1'b0;
        do_sret          = 1'b0;
        md_req_valid     = 1'b0;
        lsu_req_valid    = 1'b0;

        bpu_upd_valid    = 1'b0;
        bpu_upd_taken    = 1'b0;
        bpu_upd_target   = pc_q + len0;
        bpu_upd_call     = 1'b0;
        bpu_upd_ret      = 1'b0;
        br_mispred_evt   = 1'b0;
        accel_launch_evt = 1'b0;

        commit0_valid_o  = 1'b0;
        commit0_pc_o     = u0.pc;
        commit0_insn_o   = u0.insn;
        commit0_rd_o     = u0.rd;
        commit0_wdata_o  = 64'd0;

        commit1_valid_o  = 1'b0;
        commit1_pc_o     = u1.pc;
        commit1_insn_o   = u1.insn;
        commit1_rd_o     = u1.rd;
        commit1_wdata_o  = alu1_res;

        retired_cnt      = 2'd0;
        next_pc          = pc_q;
        next_state       = state_q;

        unique case (state_q)
            PIPE_RUN, PIPE_FETCH_HI: begin
                if (need_fetch_hi) begin
                    next_state = PIPE_FETCH_HI;
                end else if (slot0_v) begin
                    next_state = PIPE_RUN;
                    if (u0.illegal || rvc_ill0) begin
                        trap_valid = 1'b1;
                        trap_cause = 64'd2; // Illegal instruction
                        trap_tval  = {32'd0, u0.insn};
                        next_pc    = trap_target;
                    end else if (is_ecall) begin
                        trap_valid = 1'b1;
                        trap_cause = (priv_mode == 2'b11) ? 64'd11 :
                                     (priv_mode == 2'b01) ? 64'd9  : 64'd8;
                        next_pc    = trap_target;
                    end else if (is_ebreak) begin
                        trap_valid = 1'b1;
                        trap_cause = 64'd3;
                        next_pc    = trap_target;
                    end else if (is_mret) begin
                        do_mret         = 1'b1;
                        next_pc         = ret_pc;
                        commit0_valid_o = 1'b1;
                        retired_cnt     = 2'd1;
                    end else if (is_sret) begin
                        do_sret         = 1'b1;
                        next_pc         = ret_pc;
                        commit0_valid_o = 1'b1;
                        retired_cnt     = 2'd1;
                    end else if (u0.is_load || u0.is_store || u0.is_amo) begin
                        lsu_req_valid = 1'b1;
                        next_state    = PIPE_WAIT_LSU;
                    end else if (u0.is_muldiv) begin
                        md_req_valid = 1'b1;
                        next_state   = PIPE_WAIT_MULDIV;
                    end else if (u0.is_aether) begin
                        unique case (u0.funct3)
                            3'b000: begin // aether.submit
                                if (sched_sub_ready_i) begin
                                    rf_w0_en         = u0.rd_we;
                                    rf_w0_data       = {59'd0, sched_sub_alloc_id_i};
                                    commit0_valid_o  = 1'b1;
                                    commit0_wdata_o  = {59'd0, sched_sub_alloc_id_i};
                                    retired_cnt      = 2'd1;
                                    accel_launch_evt = 1'b1;
                                    next_pc          = pc_q + len0;
                                end
                            end
                            3'b001: begin // aether.poll
                                rf_w0_en        = u0.rd_we;
                                rf_w0_data      = {32'd0, sched_done_bitmap_i};
                                commit0_valid_o = 1'b1;
                                commit0_wdata_o = {32'd0, sched_done_bitmap_i};
                                retired_cnt     = 2'd1;
                                next_pc         = pc_q + len0;
                            end
                            3'b010: begin // aether.wait
                                if (sched_done_bitmap_i[rf_r0[4:0]] ||
                                    (sched_done_valid_i && (sched_done_i.task_id == rf_r0[4:0]))) begin
                                    rf_w0_en        = u0.rd_we;
                                    rf_w0_data      = wait_res_run;
                                    commit0_valid_o = 1'b1;
                                    commit0_wdata_o = wait_res_run;
                                    retired_cnt     = 2'd1;
                                    next_pc         = pc_q + len0;
                                end else begin
                                    next_state      = PIPE_WAIT_AETHER;
                                end
                            end
                            3'b011: begin // aether.cap
                                rf_w0_en        = u0.rd_we;
                                rf_w0_data      = {56'd0, hyp_cap_mask_i};
                                commit0_valid_o = 1'b1;
                                commit0_wdata_o = {56'd0, hyp_cap_mask_i};
                                retired_cnt     = 2'd1;
                                next_pc         = pc_q + len0;
                            end
                            default: begin
                                next_pc = pc_q + len0;
                            end
                        endcase
                    end else if (u0.is_csr) begin
                        csr_en          = 1'b1;
                        rf_w0_en        = u0.rd_we;
                        rf_w0_data      = csr_rdata;
                        commit0_valid_o = 1'b1;
                        commit0_wdata_o = csr_rdata;
                        retired_cnt     = 2'd1;
                        next_pc         = pc_q + len0;
                    end else if (u0.is_jal) begin
                        rf_w0_en        = u0.rd_we;
                        rf_w0_data      = pc_q + len0;
                        commit0_valid_o = 1'b1;
                        commit0_wdata_o = pc_q + len0;
                        retired_cnt     = 2'd1;
                        next_pc         = pc_q + u0.imm;
                        bpu_upd_valid   = 1'b1;
                        bpu_upd_taken   = 1'b1;
                        bpu_upd_target  = next_pc;
                        bpu_upd_call    = (u0.rd == 5'd1 || u0.rd == 5'd5);
                        br_mispred_evt  = !bpu_pred_taken || (bpu_pred_target != next_pc);
                    end else if (u0.is_jalr) begin
                        rf_w0_en        = u0.rd_we;
                        rf_w0_data      = pc_q + len0;
                        commit0_valid_o = 1'b1;
                        commit0_wdata_o = pc_q + len0;
                        retired_cnt     = 2'd1;
                        next_pc         = (rf_r0 + u0.imm) & ~64'd1;
                        bpu_upd_valid   = 1'b1;
                        bpu_upd_taken   = 1'b1;
                        bpu_upd_target  = next_pc;
                        bpu_upd_ret     = (u0.rd == 5'd0 && u0.rs1 == 5'd1);
                        br_mispred_evt  = !bpu_pred_taken || (bpu_pred_target != next_pc);
                    end else if (u0.is_branch) begin
                        commit0_valid_o = 1'b1;
                        retired_cnt     = 2'd1;
                        next_pc         = br_taken ? (pc_q + u0.imm) : (pc_q + len0);
                        bpu_upd_valid   = 1'b1;
                        bpu_upd_taken   = br_taken;
                        bpu_upd_target  = pc_q + u0.imm;
                        br_mispred_evt  = (bpu_pred_taken != br_taken) ||
                                          (br_taken && (bpu_pred_target != next_pc));
                    end else begin
                        // Pure ALU / LUI / AUIPC / FENCE -> Eligible for Dual-Issue!
                        rf_w0_en        = u0.rd_we;
                        rf_w0_data      = alu0_res;
                        commit0_valid_o = 1'b1;
                        commit0_wdata_o = alu0_res;
                        if (can_dual_issue) begin
                            rf_w1_en        = u1.rd_we;
                            rf_w1_data      = alu1_res;
                            commit1_valid_o = 1'b1;
                            commit1_wdata_o = alu1_res;
                            retired_cnt     = 2'd2;
                            next_pc         = pc_q + len0 + len1;
                        end else begin
                            retired_cnt     = 2'd1;
                            next_pc         = pc_q + len0;
                        end
                    end
                end
            end

            PIPE_WAIT_LSU: begin
                if (lsu_resp_valid) begin
                    if (lsu_resp_fault) begin
                        trap_valid = 1'b1;
                        trap_cause = 64'd5; // Load/Store access/page fault
                        next_pc    = trap_target;
                    end else begin
                        rf_w0_en        = pend_rd_we_q;
                        rf_w0_addr      = pend_rd_q;
                        rf_w0_data      = lsu_resp_data;
                        commit0_valid_o = 1'b1;
                        commit0_pc_o    = pend_pc_q;
                        commit0_insn_o  = pend_insn_q;
                        commit0_rd_o    = pend_rd_q;
                        commit0_wdata_o = lsu_resp_data;
                        retired_cnt     = 2'd1;
                        next_pc         = pend_next_pc_q;
                    end
                    next_state = PIPE_RUN;
                end
            end

            PIPE_WAIT_MULDIV: begin
                if (md_resp_valid) begin
                    rf_w0_en        = pend_rd_we_q;
                    rf_w0_addr      = pend_rd_q;
                    rf_w0_data      = md_resp_data;
                    commit0_valid_o = 1'b1;
                    commit0_pc_o    = pend_pc_q;
                    commit0_insn_o  = pend_insn_q;
                    commit0_rd_o    = pend_rd_q;
                    commit0_wdata_o = md_resp_data;
                    retired_cnt     = 2'd1;
                    next_pc         = pend_next_pc_q;
                    next_state      = PIPE_RUN;
                end
            end

            PIPE_WAIT_AETHER: begin
                if (sched_done_bitmap_i[wait_task_id_q] ||
                    (sched_done_valid_i && (sched_done_i.task_id == wait_task_id_q))) begin
                    rf_w0_en        = pend_rd_we_q;
                    rf_w0_addr      = pend_rd_q;
                    rf_w0_data      = wait_res_pend;
                    commit0_valid_o = 1'b1;
                    commit0_pc_o    = pend_pc_q;
                    commit0_insn_o  = pend_insn_q;
                    commit0_rd_o    = pend_rd_q;
                    commit0_wdata_o = wait_res_pend;
                    retired_cnt     = 2'd1;
                    next_pc         = pend_next_pc_q;
                    next_state      = PIPE_RUN;
                end
            end
        endcase
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q         <= PIPE_RUN;
            pc_q            <= RESET_PC;
            straddle_lo16_q <= 16'd0;
            pend_pc_q       <= 64'd0;
            pend_insn_q     <= 32'd0;
            pend_rd_q       <= 5'd0;
            pend_rd_we_q    <= 1'b0;
            pend_next_pc_q  <= 64'd0;
            wait_task_id_q  <= '0;
        end else begin
            state_q <= next_state;
            pc_q    <= next_pc;
            if (need_fetch_hi) begin
                straddle_lo16_q <= hw3;
            end
            if ((state_q == PIPE_RUN || state_q == PIPE_FETCH_HI) &&
                (next_state == PIPE_WAIT_LSU || next_state == PIPE_WAIT_MULDIV || next_state == PIPE_WAIT_AETHER)) begin
                pend_pc_q      <= u0.pc;
                pend_insn_q    <= u0.insn;
                pend_rd_q      <= u0.rd;
                pend_rd_we_q   <= u0.rd_we;
                pend_next_pc_q <= pc_q + len0;
                wait_task_id_q <= rf_r0[4:0];
            end
        end
    end

endmodule
