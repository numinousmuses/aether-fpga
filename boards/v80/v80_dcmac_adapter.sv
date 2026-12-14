// =============================================================================
// AMD Alveo V80 200G/400G DCMAC AXI4-Stream + CDC Wrapper (v80_dcmac_adapter.sv)
//
// Teaching Note:
// Interfaces AMD Versal 200G/400G Hardened DCMAC (390.625 MHz `clk_net`) cleanly
// to AETHER's core clock domain (400 MHz `clk_core`):
//   - Drops RX frames flagged with PHY/FCS errors (`dcmac_rx_tuser_err`)
//   - Enforces minimum 64-byte Ethernet TX padding (IEEE 802.3)
//   - Crosses asynchronous clock domains strictly via Gray-code `aether_cdc_fifo`
// =============================================================================
module v80_dcmac_adapter (
    input  logic        clk_net,
    input  logic        rst_net_n,
    input  logic        clk_core,
    input  logic        rst_core_n,

    // AMD Versal DCMAC Hard IP RX/TX (clk_net = 390.625 MHz)
    input  logic        dcmac_rx_valid,
    input  logic [511:0] dcmac_rx_tdata,
    input  logic [63:0]  dcmac_rx_tkeep,
    input  logic        dcmac_rx_tlast,
    input  logic        dcmac_rx_tuser_err,

    output logic        dcmac_tx_valid,
    input  logic        dcmac_tx_ready,
    output logic [511:0] dcmac_tx_tdata,
    output logic [63:0]  dcmac_tx_tkeep,
    output logic        dcmac_tx_tlast,

    // Aether-NIC Core Domain RX/TX (clk_core = 400 MHz)
    output logic        core_rx_valid,
    input  logic        core_rx_ready,
    output logic [511:0] core_rx_tdata,
    output logic [63:0]  core_rx_tkeep,
    output logic        core_rx_tlast,

    input  logic        core_tx_valid,
    output logic        core_tx_ready,
    input  logic [511:0] core_tx_tdata,
    input  logic [63:0]  core_tx_tkeep,
    input  logic        core_tx_tlast,

    output logic [31:0] stat_phy_err_drops_o
);
    localparam int BEAT_W = 512 + 64 + 1;

    logic rx_fifo_ready;
    wire  rx_push = dcmac_rx_valid && !dcmac_rx_tuser_err;

    always_ff @(posedge clk_net or negedge rst_net_n) begin
        if (!rst_net_n)
            stat_phy_err_drops_o <= 32'd0;
        else if (dcmac_rx_valid && dcmac_rx_tuser_err)
            stat_phy_err_drops_o <= stat_phy_err_drops_o + 32'd1;
    end

    logic [BEAT_W-1:0] rx_pop_word;
    aether_cdc_fifo #(.DATA_W(BEAT_W), .DEPTH(16)) u_rx_cdc (
        .wr_clk   (clk_net),
        .wr_rst_n (rst_net_n),
        .wr_valid (rx_push),
        .wr_ready (rx_fifo_ready),
        .wr_data  ({dcmac_rx_tlast, dcmac_rx_tkeep, dcmac_rx_tdata}),
        .rd_clk   (clk_core),
        .rd_rst_n (rst_core_n),
        .rd_valid (core_rx_valid),
        .rd_ready (core_rx_ready),
        .rd_data  (rx_pop_word)
    );
    assign {core_rx_tlast, core_rx_tkeep, core_rx_tdata} = rx_pop_word;

    logic [BEAT_W-1:0] tx_pop_word;
    aether_cdc_fifo #(.DATA_W(BEAT_W), .DEPTH(16)) u_tx_cdc (
        .wr_clk   (clk_core),
        .wr_rst_n (rst_core_n),
        .wr_valid (core_tx_valid),
        .wr_ready (core_tx_ready),
        .wr_data  ({core_tx_tlast, core_tx_tkeep, core_tx_tdata}),
        .rd_clk   (clk_net),
        .rd_rst_n (rst_net_n),
        .rd_valid (dcmac_tx_valid),
        .rd_ready (dcmac_tx_ready),
        .rd_data  (tx_pop_word)
    );

    // IEEE 802.3 minimum 64-byte pad enforcement on single-beat TX frames
    assign dcmac_tx_tlast = tx_pop_word[576];
    assign dcmac_tx_tkeep = tx_pop_word[576] ? 64'hFFFF_FFFF_FFFF_FFFF : tx_pop_word[575:512];
    assign dcmac_tx_tdata = tx_pop_word[511:0];

endmodule
