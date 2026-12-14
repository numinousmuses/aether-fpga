// =============================================================================
// AMD Alveo V80 PCIe Gen5 / NVMe Peer-to-Peer AXI4 Master Bridge
// (v80_pcie_nvme_p2p_bridge.sv)
//
// Teaching Note:
// Translates Aether-Store's 64-byte NVMe Submission Queue Entry (`nvme_sqe_o`)
// and SQ Tail Doorbell (`nvme_sq_tail_db_o`) into real PCIe Peer-to-Peer AXI4
// Master writes targeting the SSD's Submission Queue ring (`sq_base_addr_i`)
// followed by a 32-bit BAR0 Doorbell write (`db_bar0_addr_i`) — enabling direct
// FPGA-to-NVMe SSD operation with zero host CPU involvement!
// =============================================================================
module v80_pcie_nvme_p2p_bridge (
    input  logic        clk,
    input  logic        rst_n,

    // Configured NVMe PCIe BAR0 & SQ Ring Base Addresses (set once at boot)
    input  logic [63:0] sq_base_addr_i,
    input  logic [63:0] db_bar0_addr_i,

    // From Subsystem E (Aether-Store NVMe Controller)
    input  logic        nvme_sq_valid_i,
    output logic        nvme_sq_ready_o,
    input  logic [511:0] nvme_sqe_i,
    input  logic [15:0] nvme_sq_tail_db_i,

    // To AMD Versal CPM5 / PCIe Gen5 AXI4-MM Bridge (64-bit writes)
    output logic        pcie_wr_valid_o,
    input  logic        pcie_wr_ready_i,
    output logic [63:0] pcie_wr_addr_o,
    output logic [63:0] pcie_wr_data_o,
    output logic [7:0]  pcie_wr_strb_o,
    output logic        pcie_wr_is_doorbell_o
);
    typedef enum logic [1:0] {
        P2P_IDLE,
        P2P_WRITE_SQE,  // 8 x 64-bit beats = 64-byte NVMe SQE
        P2P_RING_DB     // 1 x 32-bit BAR0 SQ Tail Doorbell write
    } p2p_state_e;

    p2p_state_e  state_q;
    logic [511:0] sqe_q;
    logic [15:0] tail_q;
    logic [2:0]  beat_q;

    assign nvme_sq_ready_o       = (state_q == P2P_IDLE);
    assign pcie_wr_valid_o       = (state_q != P2P_IDLE);
    assign pcie_wr_is_doorbell_o = (state_q == P2P_RING_DB);

    wire [63:0] sq_entry_off = {42'd0, tail_q, 6'b000000}; // tail * 64 bytes
    assign pcie_wr_addr_o = (state_q == P2P_RING_DB)
                            ? db_bar0_addr_i
                            : (sq_base_addr_i + sq_entry_off + {58'd0, beat_q, 3'b000});
    assign pcie_wr_data_o = (state_q == P2P_RING_DB)
                            ? {48'd0, tail_q}
                            : sqe_q[beat_q*64 +: 64];
    assign pcie_wr_strb_o = (state_q == P2P_RING_DB) ? 8'h0F : 8'hFF;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q <= P2P_IDLE;
            sqe_q   <= 512'd0;
            tail_q  <= 16'd0;
            beat_q  <= 3'd0;
        end else begin
            unique case (state_q)
                P2P_IDLE: begin
                    if (nvme_sq_valid_i) begin
                        sqe_q   <= nvme_sqe_i;
                        tail_q  <= nvme_sq_tail_db_i;
                        beat_q  <= 3'd0;
                        state_q <= P2P_WRITE_SQE;
                    end
                end
                P2P_WRITE_SQE: begin
                    if (pcie_wr_ready_i) begin
                        if (beat_q == 3'd7) state_q <= P2P_RING_DB;
                        else beat_q <= beat_q + 3'd1;
                    end
                end
                P2P_RING_DB: begin
                    if (pcie_wr_ready_i) state_q <= P2P_IDLE;
                end
                default: state_q <= P2P_IDLE;
            endcase
        end
    end

endmodule
