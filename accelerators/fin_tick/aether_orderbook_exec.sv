// =============================================================================
// Accelerator 3: Ultra-Low-Latency Financial Tick-to-Trade Engine (aether_orderbook_exec.sv)
// Attached to Subsystem C Dispatch Lane ENG_FIN (Lane 5)
//
// Teaching Note (Demo E — Sub-100ns Wire-to-Wire Financial Processing):
// Conventional trading stacks route market-data UDP packets through NIC -> PCIe
// -> Linux/Solarflare/DPDK -> CPU strategy -> PCIe -> NIC TX (~1.5–8 µs).
//
// On AETHER, UDP port 0xAE01 market ticks flow:
//   SmartNIC Parser (1 cyc) -> Classifier (1 cyc) -> Net2Sched (1 cyc) ->
//   Scheduler (1 cyc) -> OrderBook Exec (1 cyc) -> Autonomous NIC TX Reply!
// Total internal FPGA tick-to-trade latency: ~6–8 clock cycles (~15–20 ns)!
//
// Maintains an on-chip 16-symbol target threshold book. If incoming market ask
// price (`arg0[31:0]`) <= target bid limit (`limit_price_q[sym]`), fires an
// immediate BUY order reply with `{order_action=BUY, sym, exec_price, qty}`!
// =============================================================================
module aether_orderbook_exec
    import aether_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,

    // Strategy parameter programming (by Aether-RV64 control plane)
    input  logic        cfg_we_i,
    input  logic [3:0]  cfg_sym_i,
    input  logic [31:0] cfg_limit_price_i,

    // Task dispatch from Aether-Sched (Lane 5: ENG_FIN)
    input  logic        disp_valid_i,
    output logic        disp_ready_o,
    input  task_id_t    disp_id_i,
    input  task_desc_t  disp_desc_i,

    // Task completion back to Aether-Sched
    output logic        done_valid_o,
    input  logic        done_ready_i,
    output task_done_t  done_o,

    // Direct zero-copy order reply trigger straight to Aether-NIC TX!
    output logic        order_tx_valid_o,
    input  logic        order_tx_ready_i,
    output logic [31:0] order_tx_dst_ip_o,
    output logic [15:0] order_tx_dst_port_o,
    output logic [63:0] order_tx_payload_o,
    output pd_id_t      order_tx_pd_id_o
);
    logic [31:0] limit_price_q [0:15];

    logic        done_q, tx_q;
    task_id_t    tid_q;
    pd_id_t      pd_q;
    logic [31:0] dst_ip_q;
    logic [15:0] dst_port_q;
    logic [63:0] payload_q;

    assign disp_ready_o        = !done_q && !tx_q;
    assign done_valid_o        = done_q;
    assign order_tx_valid_o    = tx_q;
    assign order_tx_dst_ip_o   = dst_ip_q;
    assign order_tx_dst_port_o = dst_port_q;
    assign order_tx_payload_o  = payload_q;
    assign order_tx_pd_id_o    = pd_q;

    always_comb begin
        done_o             = '0;
        done_o.task_id     = tid_q;
        done_o.pd_id       = pd_q;
        done_o.engine      = ENG_FIN;
        done_o.status      = 4'd0;
        done_o.exec_cycles = 16'd1;
        done_o.result      = payload_q;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            done_q     <= 1'b0;
            tx_q       <= 1'b0;
            tid_q      <= '0;
            pd_q       <= '0;
            dst_ip_q   <= 32'd0;
            dst_port_q <= 16'd0;
            payload_q  <= 64'd0;
            for (int i = 0; i < 16; i++) limit_price_q[i] <= 32'd1000; // Default $10.00 limit
        end else begin
            if (cfg_we_i) begin
                limit_price_q[cfg_sym_i] <= cfg_limit_price_i;
            end
            if (done_q && done_ready_i) done_q <= 1'b0;
            if (tx_q   && order_tx_ready_i) tx_q <= 1'b0;

            if (disp_valid_i && disp_ready_o) begin
                logic [3:0]  sym;
                logic [31:0] ask_price;
                logic [15:0] qty;
                logic        crossed;

                sym       = disp_desc_i.src_va[3:0];
                qty       = disp_desc_i.length[15:0];
                ask_price = disp_desc_i.arg0[31:0];
                crossed   = (ask_price <= limit_price_q[sym]);

                tid_q      <= disp_id_i;
                pd_q       <= disp_desc_i.pd_id;
                dst_ip_q   <= disp_desc_i.dst_va[47:16];
                dst_port_q <= disp_desc_i.dst_va[15:0];
                // Payload: {action(8'hB1=BUY, 8'h00=HOLD), 4'b0, sym[3:0], qty[15:0], ask_price[31:0]}
                payload_q  <= {crossed ? 8'hB1 : 8'h00, 4'd0, sym, qty, ask_price};
                done_q     <= 1'b1;
                tx_q       <= crossed; // Immediately shoot order out NIC TX if price crossed!
            end
        end
    end

endmodule
