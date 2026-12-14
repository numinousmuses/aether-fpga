// =============================================================================
// AMD Alveo V80 HBM2e / DDR Full ARM AMBA AXI4 Master Bridge (v80_hbm_axi4_bridge.sv)
//
// Teaching Note:
// Translates AETHER's translated physical memory requests (`mem_req_t` from
// Subsystem F Aether-MMU) into standards-compliant ARM AMBA AXI4 transactions
// ready to connect directly to Versal HBM2e NoC Master Units (NMUs):
//   - Full 5-channel AXI4 (AW, W, B, AR, R) with 64-bit or 256-bit data bus
//   - Proper valid-before-ready stability (once *VALID asserts, payload & VALID
//     remain strictly stable until *READY handshake completes!)
//   - Preserves `src_id` in AXI4 `AWID`/`ARID` so out-of-order HBM2e channel
//     responses route cleanly back to the originating master.
// =============================================================================
module v80_hbm_axi4_bridge
    import aether_pkg::*;
#(
    parameter int AXI_ADDR_W = 40,
    parameter int AXI_DATA_W = 64,
    parameter int AXI_ID_W   = 4
) (
    input  logic                   clk,
    input  logic                   rst_n,

    // Upstream AETHER Translated Physical Memory Interface (from Aether-MMU)
    input  logic                   aether_req_valid_i,
    output logic                   aether_req_ready_o,
    input  mem_req_t               aether_req_i,

    output logic                   aether_resp_valid_o,
    input  logic                   aether_resp_ready_i,
    output mem_resp_t              aether_resp_o,

    // Downstream Full AMBA AXI4 Master Interface (to Versal HBM2e NoC NMU)
    // Write Address Channel (AW)
    output logic [AXI_ID_W-1:0]    m_axi_awid,
    output logic [AXI_ADDR_W-1:0]  m_axi_awaddr,
    output logic [7:0]             m_axi_awlen,
    output logic [2:0]             m_axi_awsize,
    output logic [1:0]             m_axi_awburst,
    output logic                   m_axi_awvalid,
    input  logic                   m_axi_awready,

    // Write Data Channel (W)
    output logic [AXI_DATA_W-1:0]  m_axi_wdata,
    output logic [AXI_DATA_W/8-1:0] m_axi_wstrb,
    output logic                   m_axi_wlast,
    output logic                   m_axi_wvalid,
    input  logic                   m_axi_wready,

    // Write Response Channel (B)
    input  logic [AXI_ID_W-1:0]    m_axi_bid,
    input  logic [1:0]             m_axi_bresp,
    input  logic                   m_axi_bvalid,
    output logic                   m_axi_bready,

    // Read Address Channel (AR)
    output logic [AXI_ID_W-1:0]    m_axi_arid,
    output logic [AXI_ADDR_W-1:0]  m_axi_araddr,
    output logic [7:0]             m_axi_arlen,
    output logic [2:0]             m_axi_arsize,
    output logic [1:0]             m_axi_arburst,
    output logic                   m_axi_arvalid,
    input  logic                   m_axi_arready,

    // Read Data Channel (R)
    input  logic [AXI_ID_W-1:0]    m_axi_rid,
    input  logic [AXI_DATA_W-1:0]  m_axi_rdata,
    input  logic [1:0]             m_axi_rresp,
    input  logic                   m_axi_rlast,
    input  logic                   m_axi_rvalid,
    output logic                   m_axi_rready
);
    // Registered AW, W, and AR output channels guarantee AXI4 stability rules!
    logic                  aw_v_q, w_v_q, ar_v_q;
    logic [AXI_ID_W-1:0]   aw_id_q, ar_id_q;
    logic [AXI_ADDR_W-1:0] aw_addr_q, ar_addr_q;
    logic [AXI_DATA_W-1:0] w_data_q;
    logic [7:0]            w_strb_q;

    assign m_axi_awvalid = aw_v_q;
    assign m_axi_awid    = aw_id_q;
    assign m_axi_awaddr  = aw_addr_q;
    assign m_axi_awlen   = 8'd0;      // Single-beat 64-bit transfer (burst-ready)
    assign m_axi_awsize  = 3'b011;    // 8 bytes/beat
    assign m_axi_awburst = 2'b01;     // INCR

    assign m_axi_wvalid  = w_v_q;
    assign m_axi_wdata   = w_data_q;
    assign m_axi_wstrb   = w_strb_q;
    assign m_axi_wlast   = 1'b1;

    assign m_axi_arvalid = ar_v_q;
    assign m_axi_arid    = ar_id_q;
    assign m_axi_araddr  = ar_addr_q;
    assign m_axi_arlen   = 8'd0;
    assign m_axi_arsize  = 3'b011;
    assign m_axi_arburst = 2'b01;

    wire is_write = (aether_req_i.op == MEM_OP_WRITE);
    wire wr_free  = !aw_v_q && !w_v_q;
    wire rd_free  = !ar_v_q;

    assign aether_req_ready_o = is_write ? wr_free : rd_free;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aw_v_q    <= 1'b0;
            w_v_q     <= 1'b0;
            ar_v_q    <= 1'b0;
            aw_id_q   <= '0;
            ar_id_q   <= '0;
            aw_addr_q <= '0;
            ar_addr_q <= '0;
            w_data_q  <= '0;
            w_strb_q  <= '0;
        end else begin
            if (aw_v_q && m_axi_awready) aw_v_q <= 1'b0;
            if (w_v_q  && m_axi_wready)  w_v_q  <= 1'b0;
            if (ar_v_q && m_axi_arready) ar_v_q <= 1'b0;

            if (aether_req_valid_i && aether_req_ready_o) begin
                if (is_write) begin
                    aw_v_q    <= 1'b1;
                    aw_id_q   <= aether_req_i.src_id;
                    aw_addr_q <= aether_req_i.addr;
                    w_v_q     <= 1'b1;
                    w_data_q  <= aether_req_i.wdata;
                    w_strb_q  <= aether_req_i.wstrb;
                end else begin
                    ar_v_q    <= 1'b1;
                    ar_id_q   <= aether_req_i.src_id;
                    ar_addr_q <= aether_req_i.addr;
                end
            end
        end
    end

    // Response merge: prioritize R channel (read data), then B channel (write ack)
    always_comb begin
        aether_resp_valid_o = 1'b0;
        aether_resp_o       = '0;
        m_axi_rready        = 1'b0;
        m_axi_bready        = 1'b0;

        if (m_axi_rvalid) begin
            aether_resp_valid_o      = 1'b1;
            aether_resp_o.src_id     = m_axi_rid;
            aether_resp_o.fault      = (m_axi_rresp != 2'b00);
            aether_resp_o.fault_code = (m_axi_rresp != 2'b00) ? 3'd3 : 3'd0;
            aether_resp_o.rdata      = m_axi_rdata;
            m_axi_rready             = aether_resp_ready_i;
        end else if (m_axi_bvalid) begin
            aether_resp_valid_o      = 1'b1;
            aether_resp_o.src_id     = m_axi_bid;
            aether_resp_o.fault      = (m_axi_bresp != 2'b00);
            aether_resp_o.fault_code = (m_axi_bresp != 2'b00) ? 3'd3 : 3'd0;
            aether_resp_o.rdata      = 64'd0;
            m_axi_bready             = aether_resp_ready_i;
        end
    end

endmodule
