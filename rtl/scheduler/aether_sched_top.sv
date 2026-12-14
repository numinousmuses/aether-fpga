// =============================================================================
// Subsystem C: Aether-Sched Hardware-Native Task Scheduler Top (aether_sched_top.sv)
//
// Teaching Note:
// Uses the EXP-006 split metadata / Distributed-LUTRAM descriptor architecture:
//   - 3 Submission Producers (CPU X_AETHER, SmartNIC Net2Sched, Nested Accel)
//   - 6 Parallel Priority + EDF Engine Dispatch Lanes reading winning task
//     descriptors from a shared reset-free LUTRAM bank (`desc_ram`).
//   - 1-cycle ready dispatch, 1-cycle O(1) dependency wakeup, 3-cycle null RT!
// =============================================================================
module aether_sched_top
    import aether_pkg::*;
#(
    parameter int N_TASKS = 32
) (
    input  logic                   clk,
    input  logic                   rst_n,

    // 3 Submission Producers: [0]=CPU, [1]=SmartNIC, [2]=Nested Accelerator
    input  logic [2:0]             sub_valid_i,
    output logic [2:0]             sub_ready_o,
    input  task_desc_t             sub_desc_i [3],
    output task_id_t               sub_alloc_id_o,

    // Cancellation & Slot Reap Control
    input  logic                   cancel_valid_i,
    input  task_id_t               cancel_id_i,
    input  logic                   reap_valid_i,
    input  task_id_t               reap_id_i,

    // 6 Parallel Heterogeneous Engine Dispatch Lanes
    output logic [N_ENGINES-1:0]   eng_disp_valid_o,
    input  logic [N_ENGINES-1:0]   eng_disp_ready_i,
    output task_id_t               eng_disp_id_o   [N_ENGINES],
    output task_desc_t             eng_disp_desc_o [N_ENGINES],

    // 6 Engine Completion Return Ports
    input  logic [N_ENGINES-1:0]   eng_done_valid_i,
    output logic [N_ENGINES-1:0]   eng_done_ready_o,
    input  task_done_t             eng_done_i [N_ENGINES],

    // Broadcast Completion Notification & Live Done Bitmap
    output logic                   done_bcast_valid_o,
    output task_done_t             done_bcast_o,
    output logic [N_TASKS-1:0]     done_bitmap_o,

    // Hardware Telemetry
    output logic [63:0]            stat_submitted_o,
    output logic [63:0]            stat_dispatched_o,
    output logic [63:0]            stat_completed_o,
    output logic [$clog2(N_TASKS):0] active_count_o
);
    // Submission Producer Arbiter
    logic [2:0] sub_gnt;
    logic [1:0] sub_gnt_idx;
    logic       sub_gnt_valid;
    logic       mat_sub_ready;
    logic [2:0][3:0] sub_weights;
    assign sub_weights = {4'd4, 4'd4, 4'd4};

    aether_qos_arbiter #(.N_REQ(3)) u_sub_arb (
        .clk       (clk),
        .rst_n     (rst_n),
        .req       (sub_valid_i),
        .weight    (sub_weights),
        .grant_ack (mat_sub_ready),
        .gnt       (sub_gnt),
        .gnt_idx   (sub_gnt_idx),
        .gnt_valid (sub_gnt_valid)
    );

    assign sub_ready_o = mat_sub_ready ? sub_gnt : 3'b000;

    // Completion Return Arbiter
    logic [N_ENGINES-1:0] done_gnt;
    logic [2:0]           done_gnt_idx;
    logic                 done_gnt_valid;
    logic [N_ENGINES-1:0][3:0] done_weights;
    always_comb begin
        for (int e = 0; e < N_ENGINES; e++) done_weights[e] = 4'd2;
    end

    aether_qos_arbiter #(.N_REQ(N_ENGINES)) u_done_arb (
        .clk       (clk),
        .rst_n     (rst_n),
        .req       (eng_done_valid_i),
        .weight    (done_weights),
        .grant_ack (1'b1),
        .gnt       (done_gnt),
        .gnt_idx   (done_gnt_idx),
        .gnt_valid (done_gnt_valid)
    );

    assign eng_done_ready_o   = done_gnt;
    assign done_bcast_valid_o = done_gnt_valid;
    assign done_bcast_o       = eng_done_i[done_gnt_idx];

    // O(1) Hardware DAG Dependency Matrix + Reset-Free LUTRAM Descriptor Bank
    logic [N_TASKS-1:0] ready_vec, running_vec, combined_disp_mask;
    engine_type_e       meta_eng  [N_TASKS];
    logic [2:0]         meta_prio [N_TASKS];
    logic [15:0]        meta_dl   [N_TASKS];

    aether_dep_matrix #(.N_TASKS(N_TASKS)) u_dep_mat (
        .clk             (clk),
        .rst_n           (rst_n),
        .sub_valid_i     (sub_gnt_valid),
        .sub_ready_o     (mat_sub_ready),
        .sub_desc_i      (sub_desc_i[sub_gnt_idx]),
        .sub_alloc_id_o  (sub_alloc_id_o),
        .disp_mask_i     (combined_disp_mask),
        .disp_rd_id_i    (eng_disp_id_o),
        .disp_rd_desc_o  (eng_disp_desc_o),
        .done_valid_i    (done_gnt_valid),
        .done_id_i       (eng_done_i[done_gnt_idx].task_id),
        .cancel_valid_i  (cancel_valid_i),
        .cancel_id_i     (cancel_id_i),
        .reap_valid_i    (reap_valid_i),
        .reap_id_i       (reap_id_i),
        .ready_vec_o     (ready_vec),
        .running_vec_o   (running_vec),
        .done_bitmap_o   (done_bitmap_o),
        .meta_engine_o   (meta_eng),
        .meta_priority_o (meta_prio),
        .meta_deadline_o (meta_dl),
        .active_count_o  (active_count_o)
    );

    // 6 Parallel Lightweight Priority + EDF Engine Selectors
    logic [N_TASKS-1:0] lane_disp_onehot [N_ENGINES];

    genvar ge;
    generate
        for (ge = 0; ge < N_ENGINES; ge++) begin : gen_lane
            aether_ready_queue #(
                .N_TASKS       (N_TASKS),
                .TARGET_ENGINE (engine_type_e'(ge))
            ) u_rq (
                .ready_vec_i     (ready_vec),
                .meta_engine_i   (meta_eng),
                .meta_priority_i (meta_prio),
                .meta_deadline_i (meta_dl),
                .engine_ready_i  (eng_disp_ready_i[ge]),
                .disp_valid_o    (eng_disp_valid_o[ge]),
                .disp_task_id_o  (eng_disp_id_o[ge]),
                .disp_onehot_o   (lane_disp_onehot[ge])
            );
        end
    endgenerate

    always_comb begin
        combined_disp_mask = '0;
        for (int e = 0; e < N_ENGINES; e++) begin
            combined_disp_mask |= lane_disp_onehot[e];
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            stat_submitted_o  <= 64'd0;
            stat_dispatched_o <= 64'd0;
            stat_completed_o  <= 64'd0;
        end else begin
            logic [2:0] disp_cnt;
            disp_cnt = 3'd0;
            for (int e = 0; e < N_ENGINES; e++) begin
                if (eng_disp_valid_o[e] && eng_disp_ready_i[e]) disp_cnt = disp_cnt + 3'd1;
            end
            if (sub_gnt_valid && mat_sub_ready) stat_submitted_o <= stat_submitted_o + 64'd1;
            stat_dispatched_o <= stat_dispatched_o + {61'd0, disp_cnt};
            if (done_gnt_valid) stat_completed_o <= stat_completed_o + 64'd1;
        end
    end

endmodule
