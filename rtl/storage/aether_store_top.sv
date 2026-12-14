// =============================================================================
// Subsystem E: Aether-Store Computational Storage Engine Top (aether_store_top.sv)
//
// Teaching Note:
// Integrates:
//   1. Autonomous Hardware NVMe Host Controller (64B SQE + Doorbell + CQE + NS ACL)
//   2. Wire-Speed 512-bit Inline SQL Predicate Filter (8x64b rows/cycle = 25.6 GB/s)
//   3. Multi-Tenant Hardware KV Hash Index Engine (1-cycle GET/PUT/DEL)
//   4. Zero-Copy Storage-to-Network / Storage-to-Accelerator egress stream
// =============================================================================
module aether_store_top
    import aether_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,

    // Namespace ACL config
    input  logic        ns_cfg_we_i,
    input  logic [2:0]  ns_cfg_id_i,
    input  logic        ns_cfg_valid_i,
    input  pd_id_t      ns_cfg_pd_id_i,

    // Autonomous NVMe I/O request
    input  logic        io_req_valid_i,
    output logic        io_req_ready_o,
    input  pd_id_t      io_req_pd_id_i,
    input  logic [2:0]  io_req_ns_id_i,
    input  logic        io_req_is_write_i,
    input  logic [63:0] io_req_lba_i,
    input  logic [15:0] io_req_nlb_i,
    input  logic [63:0] io_req_prp1_i,
    input  logic [63:0] io_req_prp2_i,

    // Physical NVMe SQ/CQ Interface (PCIe P2P / Direct SSD)
    output logic        nvme_sq_valid_o,
    input  logic        nvme_sq_ready_i,
    output logic [511:0] nvme_sqe_o,
    output logic [15:0] nvme_sq_tail_db_o,
    input  logic        nvme_cq_valid_i,
    output logic        nvme_cq_ready_o,
    input  logic [127:0] nvme_cqe_i,

    // I/O Completion Notification
    output logic        io_done_valid_o,
    output logic [15:0] io_done_cid_o,
    output logic [15:0] io_done_status_o,
    output logic        io_done_acl_fault_o,

    // Inline SQL Filter Config & 512-bit NVMe Read Data Stream
    input  logic        filter_enable_i,
    input  logic [2:0]  pred_op_i,
    input  logic [63:0] pred_imm_i,
    input  logic        stat_clear_i,

    input  logic        ssd_rx_valid_i,
    output logic        ssd_rx_ready_o,
    input  logic [511:0] ssd_rx_tdata_i,
    input  logic        ssd_rx_tlast_i,

    output logic        comp_tx_valid_o,
    input  logic        comp_tx_ready_i,
    output logic [511:0] comp_tx_tdata_o,
    output logic [7:0]  comp_tx_match_mask_o,
    output logic        comp_tx_tlast_o,

    // Hardware KV Index Port
    input  logic        kv_req_valid_i,
    input  pd_id_t      kv_req_pd_id_i,
    input  logic [1:0]  kv_req_op_i,
    input  logic [63:0] kv_req_key_i,
    input  logic [63:0] kv_req_val_i,
    output logic        kv_resp_valid_o,
    output logic        kv_resp_hit_o,
    output logic [63:0] kv_resp_val_o,

    // Telemetry
    output logic [63:0] stat_rows_scanned_o,
    output logic [63:0] stat_rows_matched_o,
    output logic [63:0] stat_beats_in_o,
    output logic [63:0] stat_beats_out_o,
    output logic [15:0] last_ctrl_overhead_cyc_o,
    output logic [31:0] last_media_lat_cyc_o
);
    logic [63:0] cmds_iss, cmds_cmp, acl_den, csum;

    aether_nvme_ctrl u_nvme (
        .clk                      (clk),
        .rst_n                    (rst_n),
        .ns_cfg_we_i              (ns_cfg_we_i),
        .ns_cfg_id_i              (ns_cfg_id_i),
        .ns_cfg_valid_i           (ns_cfg_valid_i),
        .ns_cfg_pd_id_i           (ns_cfg_pd_id_i),
        .io_req_valid_i           (io_req_valid_i),
        .io_req_ready_o           (io_req_ready_o),
        .io_req_pd_id_i           (io_req_pd_id_i),
        .io_req_ns_id_i           (io_req_ns_id_i),
        .io_req_is_write_i        (io_req_is_write_i),
        .io_req_lba_i             (io_req_lba_i),
        .io_req_nlb_i             (io_req_nlb_i),
        .io_req_prp1_i            (io_req_prp1_i),
        .io_req_prp2_i            (io_req_prp2_i),
        .nvme_sq_valid_o          (nvme_sq_valid_o),
        .nvme_sq_ready_i          (nvme_sq_ready_i),
        .nvme_sqe_o               (nvme_sqe_o),
        .nvme_sq_tail_db_o        (nvme_sq_tail_db_o),
        .nvme_cq_valid_i          (nvme_cq_valid_i),
        .nvme_cq_ready_o          (nvme_cq_ready_o),
        .nvme_cqe_i               (nvme_cqe_i),
        .io_done_valid_o          (io_done_valid_o),
        .io_done_cid_o            (io_done_cid_o),
        .io_done_status_o         (io_done_status_o),
        .io_done_acl_fault_o      (io_done_acl_fault_o),
        .stat_cmds_issued_o       (cmds_iss),
        .stat_cmds_completed_o    (cmds_cmp),
        .stat_acl_denies_o        (acl_den),
        .last_ctrl_overhead_cyc_o (last_ctrl_overhead_cyc_o),
        .last_media_lat_cyc_o     (last_media_lat_cyc_o)
    );

    aether_sql_filter u_sql (
        .clk                  (clk),
        .rst_n                (rst_n),
        .filter_enable_i      (filter_enable_i),
        .pred_op_i            (pred_op_i),
        .pred_imm_i           (pred_imm_i),
        .stat_clear_i         (stat_clear_i),
        .s_valid              (ssd_rx_valid_i),
        .s_ready              (ssd_rx_ready_o),
        .s_tdata              (ssd_rx_tdata_i),
        .s_tlast              (ssd_rx_tlast_i),
        .m_valid              (comp_tx_valid_o),
        .m_ready              (comp_tx_ready_i),
        .m_tdata              (comp_tx_tdata_o),
        .m_match_mask         (comp_tx_match_mask_o),
        .m_tlast              (comp_tx_tlast_o),
        .stat_rows_scanned_o  (stat_rows_scanned_o),
        .stat_rows_matched_o  (stat_rows_matched_o),
        .stat_beats_in_o      (stat_beats_in_o),
        .stat_beats_out_o     (stat_beats_out_o),
        .integrity_checksum_o (csum)
    );

    aether_kv_engine u_kv (
        .clk          (clk),
        .rst_n        (rst_n),
        .req_valid_i  (kv_req_valid_i),
        .req_pd_id_i  (kv_req_pd_id_i),
        .req_op_i     (kv_req_op_i),
        .req_key_i    (kv_req_key_i),
        .req_val_i    (kv_req_val_i),
        .resp_valid_o (kv_resp_valid_o),
        .resp_hit_o   (kv_resp_hit_o),
        .resp_val_o   (kv_resp_val_o)
    );

endmodule
