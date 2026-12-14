// =============================================================================
// Subsystem F: Multi-Page-Size Sv39 + pd_id Isolated TLB (aether_tlb.sv)
//
// Teaching Note:
// Every heterogeneous compute engine (CPU, SmartNIC, Storage, AI/Crypto/Fin
// accelerators) needs 1-cycle virtual-to-physical translation with strict
// multi-tenant isolation.
//
// Key features:
//   - Supports Sv39 4 KiB (lvl 0), 2 MiB megapages (lvl 1), and 1 GiB gigapages (lvl 2)
//   - Every entry is tagged with BOTH `pd_id` (hardware tenant) AND `asid`
//   - Single-cycle `SFENCE.VMA` / `IOTINVAL_PD` invalidation (zero stale mappings!)
//   - Formally proved via SymbiYosys + Z3 (`formal/memory/tlb_inval.sby`)
// =============================================================================
module aether_tlb
    import aether_pkg::*;
#(
    parameter int N_ENTRIES = 16
) (
    input  logic        clk,
    input  logic        rst_n,

    // Single-cycle Translation Lookup Port
    input  logic        req_valid_i,
    input  pd_id_t      req_pd_id_i,
    input  asid_t       req_asid_i,
    input  mem_op_e     req_op_i,
    input  logic [38:0] req_va_i,

    output logic        hit_o,
    output logic        perm_ok_o,
    output logic [39:0] pa_o,

    // Refill Port (from Hardware Page Table Walker)
    input  logic        fill_valid_i,
    input  pd_id_t      fill_pd_id_i,
    input  asid_t       fill_asid_i,
    input  logic [26:0] fill_vpn_i,       // va[38:12]
    input  logic [1:0]  fill_pg_lvl_i,    // 0=4KB, 1=2MB, 2=1GB
    input  logic [27:0] fill_ppn_i,       // pa[39:12]
    input  logic        fill_r_i,
    input  logic        fill_w_i,
    input  logic        fill_x_i,
    input  logic        fill_g_i,         // Global mapping within same pd_id

    // Invalidation Port (SFENCE.VMA / Hypervisor IOTINVAL_PD)
    input  logic        inval_valid_i,
    input  logic [1:0]  inval_mode_i,     // 0=ALL, 1=BY_PD, 2=BY_ASID, 3=BY_VA
    input  pd_id_t      inval_pd_id_i,
    input  asid_t       inval_asid_i,
    input  logic [26:0] inval_vpn_i
);
    typedef struct packed {
        logic        valid;
        pd_id_t      pd_id;
        asid_t       asid;
        logic [26:0] vpn;
        logic [1:0]  pg_lvl;
        logic [27:0] ppn;
        logic        r;
        logic        w;
        logic        x;
        logic        g;
    } tlb_entry_t;

    tlb_entry_t entries_q [0:N_ENTRIES-1];
    logic [$clog2(N_ENTRIES)-1:0] repl_ptr_q;

    wire [26:0] req_vpn = req_va_i[38:12];

    // Match helper supporting 4K / 2M / 1G superpages + strict pd_id isolation
    function automatic logic entry_matches(
        input tlb_entry_t  e,
        input pd_id_t      pd,
        input asid_t       asid,
        input logic [26:0] vpn
    );
        logic pd_ok, asid_ok, vpn_ok;
        pd_ok   = (e.pd_id == pd); // NEVER bypassed even by Global bit!
        asid_ok = e.g || (e.asid == asid);
        unique case (e.pg_lvl)
            2'd2:    vpn_ok = (e.vpn[26:18] == vpn[26:18]); // 1 GiB gigapage
            2'd1:    vpn_ok = (e.vpn[26:9]  == vpn[26:9]);  // 2 MiB megapage
            default: vpn_ok = (e.vpn        == vpn);        // 4 KiB page
        endcase
        return e.valid && pd_ok && asid_ok && vpn_ok;
    endfunction

    // Single-cycle parallel CAM lookup
    logic        match_found;
    tlb_entry_t  match_ent;

    always_comb begin
        match_found = 1'b0;
        match_ent   = '0;
        for (int i = 0; i < N_ENTRIES; i++) begin
            if (!match_found && entry_matches(entries_q[i], req_pd_id_i, req_asid_i, req_vpn)) begin
                match_found = 1'b1;
                match_ent   = entries_q[i];
            end
        end

        hit_o = req_valid_i && match_found;

        unique case (req_op_i)
            MEM_OP_READ:  perm_ok_o = match_ent.r;
            MEM_OP_WRITE: perm_ok_o = match_ent.w;
            MEM_OP_FETCH: perm_ok_o = match_ent.x;
            MEM_OP_AMO:   perm_ok_o = match_ent.r && match_ent.w;
        endcase

        unique case (match_ent.pg_lvl)
            2'd2:    pa_o = {match_ent.ppn[27:18], req_va_i[29:0]}; // 1 GiB
            2'd1:    pa_o = {match_ent.ppn[27:9],  req_va_i[20:0]}; // 2 MiB
            default: pa_o = {match_ent.ppn,        req_va_i[11:0]}; // 4 KiB
        endcase
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            repl_ptr_q <= '0;
            for (int i = 0; i < N_ENTRIES; i++) entries_q[i] <= '0;
        end else if (inval_valid_i) begin
            // Invalidation takes strict priority over refill so zero stale mappings survive!
            for (int i = 0; i < N_ENTRIES; i++) begin
                unique case (inval_mode_i)
                    2'd0: entries_q[i].valid <= 1'b0;
                    2'd1: if (entries_q[i].pd_id == inval_pd_id_i) entries_q[i].valid <= 1'b0;
                    2'd2: if (entries_q[i].pd_id == inval_pd_id_i && entries_q[i].asid == inval_asid_i && !entries_q[i].g)
                              entries_q[i].valid <= 1'b0;
                    2'd3: if (entry_matches(entries_q[i], inval_pd_id_i, inval_asid_i, inval_vpn_i))
                              entries_q[i].valid <= 1'b0;
                endcase
            end
        end else if (fill_valid_i) begin
            entries_q[repl_ptr_q].valid  <= 1'b1;
            entries_q[repl_ptr_q].pd_id  <= fill_pd_id_i;
            entries_q[repl_ptr_q].asid   <= fill_asid_i;
            entries_q[repl_ptr_q].vpn    <= fill_vpn_i;
            entries_q[repl_ptr_q].pg_lvl <= fill_pg_lvl_i;
            entries_q[repl_ptr_q].ppn    <= fill_ppn_i;
            entries_q[repl_ptr_q].r      <= fill_r_i;
            entries_q[repl_ptr_q].w      <= fill_w_i;
            entries_q[repl_ptr_q].x      <= fill_x_i;
            entries_q[repl_ptr_q].g      <= fill_g_i;
            repl_ptr_q                   <= repl_ptr_q + 1'b1;
        end
    end

`ifdef FORMAL
    // Formal Proofs (SymbiYosys + Z3):
    //   P1: Strict pd_id isolation — matched entry ALWAYS belongs to req_pd_id_i!
    //   P2: Permission soundness — write hit with perm_ok NEVER comes from w==0 entry!
    //   P3: Zero stale mappings — immediately after IOTINVAL_PD(pd), NO valid entry has pd!
    logic   f_past_valid;
    logic   f_prev_inval_pd;
    pd_id_t f_prev_pd;
    initial begin
        f_past_valid    = 1'b0;
        f_prev_inval_pd = 1'b0;
        f_prev_pd       = '0;
    end
    always_ff @(posedge clk) begin
        f_past_valid    <= 1'b1;
        f_prev_inval_pd <= rst_n && inval_valid_i && (inval_mode_i == 2'd1);
        f_prev_pd       <= inval_pd_id_i;
    end

    always_comb begin
        if (!f_past_valid) assume (!rst_n);
        if (rst_n) begin
            if (hit_o) begin
                assert (match_ent.valid == 1'b1);
                assert (match_ent.pd_id == req_pd_id_i);
                if (req_op_i == MEM_OP_WRITE && perm_ok_o) assert (match_ent.w == 1'b1);
                if (req_op_i == MEM_OP_READ  && perm_ok_o) assert (match_ent.r == 1'b1);
            end
            if (f_prev_inval_pd) begin
                for (int i = 0; i < N_ENTRIES; i++) begin
                    assert (!(entries_q[i].valid && entries_q[i].pd_id == f_prev_pd));
                end
            end
        end
    end
`endif

endmodule
