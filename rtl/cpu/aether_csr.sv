// =============================================================================
// Subsystem A: Privileged CSR File & Hardware Performance Monitors (aether_csr.sv)
//
// Teaching Note:
// Supports M/S/U privilege transitions, Sv39 `satp` configuration (wired directly
// to Subsystem F Aether-MMU), trap vectors (`mtvec`/`stvec`), and 64-bit
// hardware performance counters (`mcycle`, `minstret`, branch mispredicts,
// dual-issue cycles, accelerator launches) so software can profile IPC and
// bottlenecks directly on the FPGA without external instrumentation.
// =============================================================================
module aether_csr (
    input  logic        clk,
    input  logic        rst_n,

    // CSR read/write from Lane 0 Execute
    input  logic        csr_en_i,
    input  logic [11:0] csr_addr_i,
    input  logic [2:0]  csr_op_i,     // funct3 (RW/RS/RC/RWI/RSI/RCI)
    input  logic [63:0] csr_wdata_i,
    output logic [63:0] csr_rdata_o,

    // Trap & MRET/SRET hooks
    input  logic        trap_valid_i,
    input  logic [63:0] trap_pc_i,
    input  logic [63:0] trap_cause_i,
    input  logic [63:0] trap_tval_i,
    input  logic        mret_i,
    input  logic        sret_i,

    output logic [1:0]  priv_o,       // 2'b11=M, 2'b01=S, 2'b00=U
    output logic [63:0] trap_target_o,
    output logic [63:0] ret_pc_o,
    output logic [63:0] satp_o,

    // Hardware Performance Counter increments
    input  logic [1:0]  retired_cnt_i, // 0, 1, or 2 instructions committed
    input  logic        br_mispred_i,
    input  logic        dual_issue_i,
    input  logic        accel_launch_i
);
    // Standard RISC-V CSR addresses
    localparam logic [11:0] CSR_SSTATUS    = 12'h100;
    localparam logic [11:0] CSR_STVEC      = 12'h105;
    localparam logic [11:0] CSR_SEPC       = 12'h141;
    localparam logic [11:0] CSR_SCAUSE     = 12'h142;
    localparam logic [11:0] CSR_SATP       = 12'h180;
    localparam logic [11:0] CSR_MSTATUS    = 12'h300;
    localparam logic [11:0] CSR_MISA       = 12'h301;
    localparam logic [11:0] CSR_MIE        = 12'h304;
    localparam logic [11:0] CSR_MTVEC      = 12'h305;
    localparam logic [11:0] CSR_MSCRATCH   = 12'h340;
    localparam logic [11:0] CSR_MEPC       = 12'h341;
    localparam logic [11:0] CSR_MCAUSE     = 12'h342;
    localparam logic [11:0] CSR_MTVAL      = 12'h343;
    localparam logic [11:0] CSR_MCYCLE     = 12'hB00;
    localparam logic [11:0] CSR_MINSTRET   = 12'hB02;
    localparam logic [11:0] CSR_MHPM3_BRM  = 12'hB03; // Branch mispredicts
    localparam logic [11:0] CSR_MHPM4_DUAL = 12'hB04; // Dual-issue cycles
    localparam logic [11:0] CSR_MHPM5_ACC  = 12'hB05; // X_AETHER launches
    localparam logic [11:0] CSR_MHARTID    = 12'hF14;

    logic [1:0]  priv_q;
    logic [63:0] mstatus_q, mie_q, mtvec_q, mscratch_q, mepc_q, mcause_q, mtval_q;
    logic [63:0] stvec_q, sepc_q, scause_q, satp_q;
    logic [63:0] mcycle_q, minstret_q, hpm_brm_q, hpm_dual_q, hpm_acc_q;

    // MISA: RV64IMAC + S + U + X (non-standard X_AETHER extension)
    localparam logic [63:0] MISA_VAL = 64'h8000_0000_0094_1105;

    assign priv_o        = priv_q;
    assign trap_target_o = {mtvec_q[63:2], 2'b00};
    assign ret_pc_o      = mret_i ? mepc_q : sepc_q;
    assign satp_o        = satp_q;

    always_comb begin
        unique case (csr_addr_i)
            CSR_MSTATUS:    csr_rdata_o = mstatus_q;
            CSR_SSTATUS:    csr_rdata_o = mstatus_q & 64'h0000_0003_000D_E162;
            CSR_MISA:       csr_rdata_o = MISA_VAL;
            CSR_MIE:        csr_rdata_o = mie_q;
            CSR_MTVEC:      csr_rdata_o = mtvec_q;
            CSR_STVEC:      csr_rdata_o = stvec_q;
            CSR_MSCRATCH:   csr_rdata_o = mscratch_q;
            CSR_MEPC:       csr_rdata_o = mepc_q;
            CSR_SEPC:       csr_rdata_o = sepc_q;
            CSR_MCAUSE:     csr_rdata_o = mcause_q;
            CSR_SCAUSE:     csr_rdata_o = scause_q;
            CSR_MTVAL:      csr_rdata_o = mtval_q;
            CSR_SATP:       csr_rdata_o = satp_q;
            CSR_MCYCLE:     csr_rdata_o = mcycle_q;
            CSR_MINSTRET:   csr_rdata_o = minstret_q;
            CSR_MHPM3_BRM:  csr_rdata_o = hpm_brm_q;
            CSR_MHPM4_DUAL: csr_rdata_o = hpm_dual_q;
            CSR_MHPM5_ACC:  csr_rdata_o = hpm_acc_q;
            CSR_MHARTID:    csr_rdata_o = 64'd0;
            default:        csr_rdata_o = 64'd0;
        endcase
    end

    logic [63:0] next_val;
    always_comb begin
        unique case (csr_op_i[1:0])
            2'b01:   next_val = csr_wdata_i;                 // RW
            2'b10:   next_val = csr_rdata_o | csr_wdata_i;   // RS
            2'b11:   next_val = csr_rdata_o & ~csr_wdata_i;  // RC
            default: next_val = csr_rdata_o;
        endcase
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            priv_q     <= 2'b11; // Boot in Machine Mode
            mstatus_q  <= 64'h0000_000A_0000_1800; // SXL=64, UXL=64, MPP=M
            mie_q      <= 64'd0;
            mtvec_q    <= 64'd0;
            stvec_q    <= 64'd0;
            mscratch_q <= 64'd0;
            mepc_q     <= 64'd0;
            sepc_q     <= 64'd0;
            mcause_q   <= 64'd0;
            scause_q   <= 64'd0;
            mtval_q    <= 64'd0;
            satp_q     <= 64'd0;
            mcycle_q   <= 64'd0;
            minstret_q <= 64'd0;
            hpm_brm_q  <= 64'd0;
            hpm_dual_q <= 64'd0;
            hpm_acc_q  <= 64'd0;
        end else begin
            mcycle_q   <= mcycle_q + 64'd1;
            minstret_q <= minstret_q + {62'd0, retired_cnt_i};
            if (br_mispred_i)   hpm_brm_q  <= hpm_brm_q + 64'd1;
            if (dual_issue_i)   hpm_dual_q <= hpm_dual_q + 64'd1;
            if (accel_launch_i) hpm_acc_q  <= hpm_acc_q + 64'd1;

            if (trap_valid_i) begin
                mepc_q          <= trap_pc_i;
                mcause_q        <= trap_cause_i;
                mtval_q         <= trap_tval_i;
                mstatus_q[12:11] <= priv_q; // MPP
                mstatus_q[7]    <= mstatus_q[3]; // MPIE <= MIE
                mstatus_q[3]    <= 1'b0;
                priv_q          <= 2'b11;
            end else if (mret_i) begin
                priv_q          <= mstatus_q[12:11];
                mstatus_q[3]    <= mstatus_q[7];
                mstatus_q[7]    <= 1'b1;
                mstatus_q[12:11] <= 2'b00;
            end else if (sret_i) begin
                priv_q          <= {1'b0, mstatus_q[8]};
                mstatus_q[1]    <= mstatus_q[5];
                mstatus_q[5]    <= 1'b1;
            end else if (csr_en_i) begin
                unique case (csr_addr_i)
                    CSR_MSTATUS:  mstatus_q  <= next_val;
                    CSR_MIE:      mie_q      <= next_val;
                    CSR_MTVEC:    mtvec_q    <= next_val;
                    CSR_STVEC:    stvec_q    <= next_val;
                    CSR_MSCRATCH: mscratch_q <= next_val;
                    CSR_MEPC:     mepc_q     <= next_val;
                    CSR_SEPC:     sepc_q     <= next_val;
                    CSR_MCAUSE:   mcause_q   <= next_val;
                    CSR_SCAUSE:   scause_q   <= next_val;
                    CSR_MTVAL:    mtval_q    <= next_val;
                    CSR_SATP:     satp_q     <= next_val;
                    default: ;
                endcase
            end
        end
    end

endmodule
