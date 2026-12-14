// =============================================================================
// Subsystem D: Hardware Capability & DMA Isolation Firewall (aether_hyp_firewall.sv)
//
// Teaching Note:
// In a multi-tenant cloud FPGA, software checks on the host CPU are far too
// slow and cannot stop a buggy or adversarial tenant accelerator from issuing
// rogue DMA reads/writes into a neighbor's memory.
//
// `aether_hyp_firewall` sits inline at EVERY tenant boundary with ZERO latency
// overhead on valid transactions (1-cycle combinational/registered check):
//   1. Checks `tenant_active_q[req.pd_id]`.
//   2. Checks `cap_mask` (`mem_read` for READ/FETCH, `mem_write` for WRITE/AMO).
//   3. Checks address bounds `base_q[pd] <= req.addr <= limit_q[pd]` (for
//      physical/windowed accesses; VA accesses additionally checked by Aether-MMU).
//   4. Checks per-tenant transaction quota (`quota_q[pd] > 0` or unlimited `0xFFFF`).
//   5. On violation: DROPS the downstream request (`m_req_valid_o = 0`), logs
//      the violation, and returns a clean fault response so the shared fabric
//      NEVER deadlocks!
// =============================================================================
module aether_hyp_firewall
    import aether_pkg::*;
#(
    parameter int N_TENANTS = 16
) (
    input  logic        clk,
    input  logic        rst_n,

    // Hypervisor Control Plane Configuration (Privileged / Rust Control Plane)
    input  logic        cfg_we_i,
    input  pd_id_t      cfg_pd_id_i,
    input  logic        cfg_active_i,
    input  cap_mask_t   cfg_caps_i,
    input  logic [39:0] cfg_base_addr_i,
    input  logic [39:0] cfg_limit_addr_i,
    input  logic [15:0] cfg_quota_i,      // 16'hFFFF = unlimited

    // Upstream Tenant Memory/DMA Request
    input  logic        s_req_valid_i,
    output logic        s_req_ready_o,
    input  mem_req_t    s_req_i,

    // Downstream Authorized Request (to Aether-MMU / Memory)
    output logic        m_req_valid_o,
    input  logic        m_req_ready_i,
    output mem_req_t    m_req_o,

    // Inline Fault Response Injection (for blocked requests)
    output logic        fault_resp_valid_o,
    output mem_resp_t   fault_resp_o,

    // Security Telemetry & Audit Log
    output logic [63:0] stat_allowed_o,
    output logic [63:0] stat_blocked_o,
    output logic        last_fault_valid_o,
    output pd_id_t      last_fault_pd_o,
    output logic [39:0] last_fault_addr_o,
    output logic [2:0]  last_fault_code_o
);
    logic        active_q [0:N_TENANTS-1];
    cap_mask_t   caps_q   [0:N_TENANTS-1];
    logic [39:0] base_q   [0:N_TENANTS-1];
    logic [39:0] limit_q  [0:N_TENANTS-1];
    logic [15:0] quota_q  [0:N_TENANTS-1];

    wire pd_id_t pd = s_req_i.pd_id;

    // Inline 1-cycle permission & bounds check
    logic cap_ok, range_ok, quota_ok, req_allowed;
    logic [2:0] deny_code;

    always_comb begin
        unique case (s_req_i.op)
            MEM_OP_READ, MEM_OP_FETCH: cap_ok = caps_q[pd].mem_read;
            MEM_OP_WRITE:              cap_ok = caps_q[pd].mem_write;
            MEM_OP_AMO:                cap_ok = caps_q[pd].mem_read && caps_q[pd].mem_write;
        endcase

        // Bounds check always enforced on physical accesses (and window-checked on VA when limit!=0)
        range_ok = (s_req_i.addr >= base_q[pd]) && (s_req_i.addr <= limit_q[pd]);
        quota_ok = (quota_q[pd] != 16'd0);

        req_allowed = active_q[pd] && cap_ok && range_ok && quota_ok;

        if (!active_q[pd] || !cap_ok)
            deny_code = 3'd1; // CAP_DENY
        else if (!range_ok)
            deny_code = 3'd2; // RANGE_FAULT
        else
            deny_code = 3'd5; // QUOTA_EXCEEDED
    end

    // Downstream request is ONLY valid when strictly authorized!
    assign m_req_valid_o = s_req_valid_i && req_allowed;
    assign m_req_o       = s_req_i;
    // Blocked requests are immediately absorbed & faulted (never stall bus)
    assign s_req_ready_o = req_allowed ? m_req_ready_i : 1'b1;

    wire fire_allow = s_req_valid_i && req_allowed && m_req_ready_i;
    wire fire_block = s_req_valid_i && !req_allowed;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            stat_allowed_o     <= 64'd0;
            stat_blocked_o     <= 64'd0;
            fault_resp_valid_o <= 1'b0;
            fault_resp_o       <= '0;
            last_fault_valid_o <= 1'b0;
            last_fault_pd_o    <= '0;
            last_fault_addr_o  <= '0;
            last_fault_code_o  <= '0;
            for (int i = 0; i < N_TENANTS; i++) begin
                active_q[i] <= 1'b0;
                caps_q[i]   <= '0;
                base_q[i]   <= 40'd0;
                limit_q[i]  <= 40'd0;
                quota_q[i]  <= 16'd0;
            end
        end else begin
            fault_resp_valid_o <= 1'b0;

            if (cfg_we_i) begin
                active_q[cfg_pd_id_i] <= cfg_active_i;
                caps_q[cfg_pd_id_i]   <= cfg_caps_i;
                base_q[cfg_pd_id_i]   <= cfg_base_addr_i;
                limit_q[cfg_pd_id_i]  <= cfg_limit_addr_i;
                quota_q[cfg_pd_id_i]  <= cfg_quota_i;
            end

            if (fire_allow) begin
                stat_allowed_o <= stat_allowed_o + 64'd1;
                if (quota_q[pd] != 16'hFFFF && quota_q[pd] > 16'd0) begin
                    quota_q[pd] <= quota_q[pd] - 16'd1;
                end
            end

            if (fire_block) begin
                stat_blocked_o         <= stat_blocked_o + 64'd1;
                fault_resp_valid_o     <= 1'b1;
                fault_resp_o.src_id    <= s_req_i.src_id;
                fault_resp_o.fault     <= 1'b1;
                fault_resp_o.fault_code<= deny_code;
                fault_resp_o.rdata     <= 64'd0;
                last_fault_valid_o     <= 1'b1;
                last_fault_pd_o        <= pd;
                last_fault_addr_o      <= s_req_i.addr;
                last_fault_code_o      <= deny_code;
            end
        end
    end

`ifdef FORMAL
    // Formal Security Proofs (SymbiYosys + Z3):
    //   P_ISO_ACTIVE : An inactive tenant can NEVER emit an authorized request.
    //   P_ISO_BOUNDS : An out-of-bounds address can NEVER cross downstream.
    //   P_ISO_CAP    : A write without CAP_MEM_W or read without CAP_MEM_R can NEVER pass.
    //   P_ISO_QUOTA  : A zero-quota tenant can NEVER pass.
    logic f_past_valid;
    initial f_past_valid = 1'b0;
    always_ff @(posedge clk) f_past_valid <= 1'b1;

    always_comb begin
        if (!f_past_valid) assume (!rst_n);
        if (rst_n && m_req_valid_o) begin
            assert (active_q[m_req_o.pd_id] == 1'b1);
            assert (m_req_o.addr >= base_q[m_req_o.pd_id]);
            assert (m_req_o.addr <= limit_q[m_req_o.pd_id]);
            assert (quota_q[m_req_o.pd_id] != 16'd0);
            if (m_req_o.op == MEM_OP_WRITE)
                assert (caps_q[m_req_o.pd_id].mem_write == 1'b1);
            if (m_req_o.op == MEM_OP_READ || m_req_o.op == MEM_OP_FETCH)
                assert (caps_q[m_req_o.pd_id].mem_read == 1'b1);
        end
    end
`endif

endmodule
