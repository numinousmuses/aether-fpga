// =============================================================================
// Subsystem D: Per-Tenant Interrupt Virtualizer & Flood Limiter (aether_irq_virt.sv)
//
// Teaching Note:
// Prevents interrupt-flooding DoS attacks where a buggy or malicious tenant
// asserts interrupts every cycle to starve Aether-RV64 management firmware.
// Each tenant slot gets a cooldown window (`min_period_i` cycles between IRQs).
// =============================================================================
module aether_irq_virt #(
    parameter int N_SLOTS = 4
) (
    input  logic               clk,
    input  logic               rst_n,
    input  logic [7:0]         min_period_i,
    input  logic [N_SLOTS-1:0] slot_irq_i,
    output logic [N_SLOTS-1:0] virt_irq_o,
    output logic [N_SLOTS-1:0] irq_throttled_o
);
    logic [7:0] cooldown_q [0:N_SLOTS-1];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            virt_irq_o      <= '0;
            irq_throttled_o <= '0;
            for (int i = 0; i < N_SLOTS; i++) cooldown_q[i] <= 8'd0;
        end else begin
            for (int i = 0; i < N_SLOTS; i++) begin
                virt_irq_o[i]      <= 1'b0;
                irq_throttled_o[i] <= 1'b0;
                if (cooldown_q[i] != 8'd0) begin
                    cooldown_q[i] <= cooldown_q[i] - 8'd1;
                    if (slot_irq_i[i]) irq_throttled_o[i] <= 1'b1;
                end else if (slot_irq_i[i]) begin
                    virt_irq_o[i] <= 1'b1;
                    cooldown_q[i] <= min_period_i;
                end
            end
        end
    end

endmodule
