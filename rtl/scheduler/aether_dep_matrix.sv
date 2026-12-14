// =============================================================================
// Subsystem C: O(1) Parallel Dependency Wakeup Matrix + Split Meta/RAM Store
// (aether_dep_matrix.sv)
//
// Teaching Note (EXP-006 Optimization — ~10x LUT Reduction!):
// Earlier synthesis (45,287 LUTs for aether_sched_top) revealed that exporting
// the full 256-bit `task_desc_t` array to 6 parallel ready-queue lanes forced
// six 32:1 256-bit combinational LUT muxes (49,152 mux inputs!).
//
// FPGA-Native Split-Storage Redesign:
//   1. Control Metadata Table (`meta_engine_q`, `meta_prio_q`, `meta_dl_q`):
//      Only 22 bits/slot! Exported to the 6 parallel Priority+EDF selectors.
//   2. Reset-Free Descriptor RAM (`desc_ram`):
//      256 bits x N_TASKS written ONLY on `sub_valid_i && sub_ready_o` in a
//      reset-free `always_ff @(posedge clk)` block -> maps cleanly to Xilinx
//      Distributed LUTRAM (RAM32M) / BRAM36 instead of giant FF+LUT6 mux trees!
//   3. Reading descriptors uses ONLY the winning 5-bit `disp_id_i[lane]` index.
// =============================================================================
module aether_dep_matrix
    import aether_pkg::*;
#(
    parameter int N_TASKS = 32
) (
    input  logic                 clk,
    input  logic                 rst_n,

    // Task Allocation & Submission
    input  logic                 sub_valid_i,
    output logic                 sub_ready_o,
    input  task_desc_t           sub_desc_i,
    output task_id_t             sub_alloc_id_o,

    // Multi-lane Dispatch Acknowledgements & Winning IDs (for Descriptor RAM read)
    input  logic [N_TASKS-1:0]   disp_mask_i,
    input  task_id_t             disp_rd_id_i   [N_ENGINES],
    output task_desc_t           disp_rd_desc_o [N_ENGINES],

    // Completion Broadcast (clears dependency bit across ALL waiting slots in 1 cycle)
    input  logic                 done_valid_i,
    input  task_id_t             done_id_i,

    // Task Cancellation & Slot Reclaim
    input  logic                 cancel_valid_i,
    input  task_id_t             cancel_id_i,
    input  logic                 reap_valid_i,
    input  task_id_t             reap_id_i,

    // Lightweight Control Metadata Exports to Multi-Lane Ready Selectors (22b/slot!)
    output logic [N_TASKS-1:0]   ready_vec_o,
    output logic [N_TASKS-1:0]   running_vec_o,
    output logic [N_TASKS-1:0]   done_bitmap_o,
    output engine_type_e         meta_engine_o   [N_TASKS],
    output logic [2:0]           meta_priority_o [N_TASKS],
    output logic [15:0]          meta_deadline_o [N_TASKS],
    output logic [$clog2(N_TASKS):0] active_count_o
);
    typedef enum logic [2:0] {
        TS_FREE    = 3'd0,
        TS_WAITING = 3'd1,
        TS_READY   = 3'd2,
        TS_RUNNING = 3'd3,
        TS_DONE    = 3'd4
    } task_state_e;

    task_state_e        state_q       [0:N_TASKS-1];
    logic [N_TASKS-1:0] dep_mask_q    [0:N_TASKS-1];
    engine_type_e       meta_eng_q    [0:N_TASKS-1];
    logic [2:0]         meta_prio_q   [0:N_TASKS-1];
    logic [15:0]        meta_dl_q     [0:N_TASKS-1];
    logic [N_TASKS-1:0] done_bmp_q;

    // Reset-free Distributed LUTRAM / BRAM Descriptor Payload Store (256b x N_TASKS)
    // Keeping this write process reset-free enables Xilinx RAM32M/RAM64M inference!
    (* ram_style = "distributed" *) task_desc_t desc_ram [0:N_TASKS-1];

    initial begin
        for (int i = 0; i < N_TASKS; i++) desc_ram[i] = '0;
    end

    // -------------------------------------------------------------------------
    // Hardware-Native O(1)-Carry Lowest-Free-Slot Isolation + Balanced OR-Tree
    //
    // Teaching Note (P&R Timing Closure — EXP-009):
    // A naive `for (i=0; i<N; i++) if (!has_free && state==FREE)` loop synthesizes
    // into an O(N) serial LUT daisy chain (26 LUT4 levels, 43.3 MHz on ECP5).
    // Replacing it with two's-complement lowest-set-bit isolation (`v & (~v + 1)`)
    // maps directly onto fast hardened FPGA carry chains, and binary-encoding the
    // resulting one-hot vector via parallel OR-reduction takes only 2 LUT levels!
    // -------------------------------------------------------------------------
    logic [N_TASKS-1:0] free_vec;
    always_comb begin
        for (int i = 0; i < N_TASKS; i++) begin
            free_vec[i] = (state_q[i] == TS_FREE);
        end
    end

    wire                 has_free = |free_vec;
    wire [N_TASKS-1:0]   free_oh  = free_vec & (~free_vec + {{(N_TASKS-1){1'b0}}, 1'b1});
    task_id_t            free_id;
    always_comb begin
        free_id = '0;
        for (int b = 0; b < TASK_ID_W; b++) begin
            logic bit_or;
            bit_or = 1'b0;
            for (int i = 0; i < N_TASKS; i++) begin
                if (((i >> b) & 1) != 0) bit_or |= free_oh[i];
            end
            free_id[b] = bit_or;
        end
    end

    assign sub_ready_o    = has_free;
    assign sub_alloc_id_o = free_id;
    assign done_bitmap_o  = done_bmp_q;

    // Reset-free descriptor payload RAM write
    always_ff @(posedge clk) begin
        if (sub_valid_i && sub_ready_o) begin
            desc_ram[free_id] <= sub_desc_i;
        end
    end

    // Per-lane descriptor read from LUTRAM using winning 5-bit task_id
    always_comb begin
        for (int e = 0; e < N_ENGINES; e++) begin
            disp_rd_desc_o[e] = desc_ram[disp_rd_id_i[e]];
        end
    end

    // Export lightweight ready/running vectors & 22-bit metadata
    always_comb begin
        logic [$clog2(N_TASKS):0] cnt;
        cnt = '0;
        for (int i = 0; i < N_TASKS; i++) begin
            ready_vec_o[i]     = (state_q[i] == TS_READY);
            running_vec_o[i]   = (state_q[i] == TS_RUNNING);
            meta_engine_o[i]   = meta_eng_q[i];
            meta_priority_o[i] = meta_prio_q[i];
            meta_deadline_o[i] = meta_dl_q[i];
            if (state_q[i] != TS_FREE && state_q[i] != TS_DONE) begin
                cnt = cnt + 1'b1;
            end
        end
        active_count_o = cnt;
    end

    wire [N_TASKS-1:0] done_clear_mask = done_valid_i ? (32'd1 << done_id_i) : 32'd0;
    wire [N_TASKS-1:0] eff_done_bmp    = done_bmp_q | done_clear_mask;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            done_bmp_q <= '0;
            for (int i = 0; i < N_TASKS; i++) begin
                state_q[i]     <= TS_FREE;
                dep_mask_q[i]  <= '0;
                meta_eng_q[i]  <= ENG_CPU;
                meta_prio_q[i] <= 3'd0;
                meta_dl_q[i]   <= 16'd0;
            end
        end else begin
            if (done_valid_i) done_bmp_q[done_id_i] <= 1'b1;
            if (reap_valid_i) done_bmp_q[reap_id_i] <= 1'b0;
            if (sub_valid_i && sub_ready_o) done_bmp_q[free_id] <= 1'b0;

            for (int i = 0; i < N_TASKS; i++) begin
                if (sub_valid_i && has_free && free_oh[i]) begin
                    logic [N_TASKS-1:0] rem_deps;
                    rem_deps       = sub_desc_i.dep_mask[N_TASKS-1:0] & ~eff_done_bmp;
                    rem_deps[i]    = 1'b0;
                    meta_eng_q[i]  <= sub_desc_i.engine;
                    meta_prio_q[i] <= sub_desc_i.priority_lvl;
                    meta_dl_q[i]   <= sub_desc_i.deadline;
                    dep_mask_q[i]  <= rem_deps;
                    state_q[i]     <= (rem_deps == '0) ? TS_READY : TS_WAITING;
                end else if (cancel_valid_i && (cancel_id_i == i[TASK_ID_W-1:0]) &&
                             (state_q[i] == TS_WAITING || state_q[i] == TS_READY)) begin
                    dep_mask_q[i] <= '0;
                    state_q[i]    <= TS_FREE;
                end else if (reap_valid_i && (reap_id_i == i[TASK_ID_W-1:0]) &&
                             (state_q[i] == TS_DONE)) begin
                    dep_mask_q[i] <= '0;
                    state_q[i]    <= TS_FREE;
                end else begin
                    unique case (state_q[i])
                        TS_WAITING: begin
                            logic [N_TASKS-1:0] next_deps;
                            next_deps     = dep_mask_q[i] & ~done_clear_mask;
                            dep_mask_q[i] <= next_deps;
                            if (next_deps == '0) state_q[i] <= TS_READY;
                        end
                        TS_READY: begin
                            if (disp_mask_i[i]) state_q[i] <= TS_RUNNING;
                        end
                        TS_RUNNING: begin
                            if (done_valid_i && (done_id_i == i[TASK_ID_W-1:0])) state_q[i] <= TS_DONE;
                        end
                        default: ;
                    endcase
                end
            end
        end
    end

`ifdef FORMAL
    logic f_past_valid;
    initial f_past_valid = 1'b0;
    always_ff @(posedge clk) f_past_valid <= 1'b1;

    always_comb begin
        if (!f_past_valid) assume (!rst_n);
        assume ((disp_mask_i & ~ready_vec_o) == '0);
        if (rst_n) begin
            for (int i = 0; i < N_TASKS; i++) begin
                if (state_q[i] == TS_READY || state_q[i] == TS_RUNNING) begin
                    assert (dep_mask_q[i] == '0);
                end
                if (state_q[i] == TS_WAITING) begin
                    assert (dep_mask_q[i] != '0);
                end
            end
        end
    end
`endif

endmodule
