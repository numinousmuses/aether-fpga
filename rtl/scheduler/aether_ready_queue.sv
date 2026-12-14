// =============================================================================
// Subsystem C: Priority + EDF Ready-Task Selector (aether_ready_queue.sv)
//
// Teaching Note:
// Instantiated once per heterogeneous engine lane (6 lanes in parallel!).
// Among all READY tasks targeting `TARGET_ENGINE`, selects the highest-priority
// task (tie-breaking by earliest deadline, i.e., smallest `deadline` value) in
// a single clock cycle, enabling up to 6 dispatches/cycle (2.4 Gdec/s @ 400MHz).
// =============================================================================
module aether_ready_queue
    import aether_pkg::*;
#(
    parameter int           N_TASKS       = 32,
    parameter engine_type_e TARGET_ENGINE = ENG_AI_VEC
) (
    input  logic [N_TASKS-1:0] ready_vec_i,
    input  task_desc_t         desc_table_i [N_TASKS],
    input  logic               engine_ready_i,

    output logic               disp_valid_o,
    output task_id_t           disp_task_id_o,
    output task_desc_t         disp_desc_o,
    output logic [N_TASKS-1:0] disp_onehot_o
);
    always_comb begin
        logic        found;
        logic        better;
        task_id_t    best_id;
        logic [2:0]  best_prio;
        logic [15:0] best_dl;

        found     = 1'b0;
        better    = 1'b0;
        best_id   = '0;
        best_prio = 3'd0;
        best_dl   = 16'hFFFF;

        for (int i = 0; i < N_TASKS; i++) begin
            better = 1'b0;
            if (ready_vec_i[i] && (desc_table_i[i].engine == TARGET_ENGINE)) begin
                better = !found ||
                         (desc_table_i[i].priority_lvl > best_prio) ||
                         ((desc_table_i[i].priority_lvl == best_prio) &&
                          (desc_table_i[i].deadline < best_dl));
                if (better) begin
                    found     = 1'b1;
                    best_id   = i[TASK_ID_W-1:0];
                    best_prio = desc_table_i[i].priority_lvl;
                    best_dl   = desc_table_i[i].deadline;
                end
            end
        end

        disp_valid_o   = found;
        disp_task_id_o = best_id;
        disp_desc_o    = desc_table_i[best_id];
        disp_onehot_o  = (found && engine_ready_i) ? (32'd1 << best_id) : 32'd0;
    end

endmodule
