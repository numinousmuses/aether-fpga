// =============================================================================
// AETHER Platform Unified Hardware Package (aether_pkg.sv)
//
// Teaching Note:
// Every large SoC succeeds or fails on its interface contracts. Defining a
// single canonical package BEFORE building the six subsystems guarantees:
//   1. Hardware Protection Domains (pd_id) propagate identically across CPU,
//      SmartNIC, Scheduler, Hypervisor, Storage, and MMU.
//   2. Task Descriptors (task_desc_t) can be created by Aether-RV64 (via
//      X_AETHER), Aether-NIC (via Net2Sched), or accelerators (nested tasks)
//      with ZERO format translation overhead.
//   3. All structs pack cleanly into power-of-two FPGA BRAM/URAM widths.
// =============================================================================
package aether_pkg;

    // -------------------------------------------------------------------------
    // Platform Sizing Constants
    // -------------------------------------------------------------------------
    localparam int PD_ID_W      = 4;   // Up to 16 concurrent hardware tenants
    localparam int ASID_W       = 16;  // RISC-V Sv39 ASID width
    localparam int VA_W         = 39;  // Sv39 virtual address width
    localparam int PA_W         = 40;  // Platform physical address width (1 TB)
    localparam int DATA_W       = 64;  // Scalar data width (RV64)
    localparam int AXIS_DATA_W  = 512; // 64 bytes/beat -> 200G @ 390.625 MHz
    localparam int AXIS_KEEP_W  = 64;
    localparam int MAX_TASKS    = 32;  // Active hardware DAG slots in Aether-Sched
    localparam int TASK_ID_W    = 5;   // $clog2(MAX_TASKS)
    localparam int N_ENGINES    = 6;   // Heterogeneous engine lanes

    typedef logic [PD_ID_W-1:0]   pd_id_t;
    typedef logic [ASID_W-1:0]    asid_t;
    typedef logic [TASK_ID_W-1:0] task_id_t;

    // -------------------------------------------------------------------------
    // Heterogeneous Compute Engine Lanes (Subsystem C Dispatch Targets)
    // -------------------------------------------------------------------------
    typedef enum logic [2:0] {
        ENG_CPU    = 3'd0, // Aether-RV64 programmable control/scalar core
        ENG_AI_VEC = 3'd1, // Vector / AI MAC accelerator
        ENG_CRYPTO = 3'd2, // Cryptographic hash/cipher/signature engine
        ENG_NET    = 3'd3, // Aether-NIC autonomous packet transmit engine
        ENG_STOR   = 3'd4, // Aether-Store computational NVMe engine
        ENG_FIN    = 3'd5  // Ultra-low-latency Financial / User vFPGA slot
    } engine_type_e;

    // -------------------------------------------------------------------------
    // Hardware Capability Bitmask (Enforced in 1 cycle by Aether-Hyp)
    // -------------------------------------------------------------------------
    typedef struct packed {
        logic accel_use;   // Bit 7: Permitted to dispatch onto shared accelerators
        logic sched_sub;   // Bit 6: Permitted to submit tasks to Aether-Sched
        logic stor_write;  // Bit 5: Permitted to write NVMe namespaces
        logic stor_read;   // Bit 4: Permitted to read NVMe namespaces
        logic net_tx;      // Bit 3: Permitted to transmit network packets
        logic net_rx;      // Bit 2: Permitted to receive network packets
        logic mem_write;   // Bit 1: Permitted to write shared memory / DMA
        logic mem_read;    // Bit 0: Permitted to read shared memory / DMA
    } cap_mask_t;

    // -------------------------------------------------------------------------
    // Hardware Task Descriptor (256 bits = 4 x 64b words = half cache line)
    //
    // Teaching Note:
    // Fixed-width 256-bit descriptors let the SmartNIC parser, RISC-V X_AETHER
    // unit, and Hardware Scheduler transfer complete task graphs in a single
    // cycle without pointer-chasing host DRAM.
    // -------------------------------------------------------------------------
    typedef struct packed {
        logic [31:0]  dep_mask;     // Bit i=1 => must wait for task_id i to complete
        logic [15:0]  deadline;     // Relative/epoch deadline for EDF priority
        logic [2:0]   priority_lvl; // 3-bit static priority (7 = highest)
        engine_type_e engine;       // Target heterogeneous engine lane
        pd_id_t       pd_id;        // Hardware-stamped Protection Domain (unforgeable)
        logic [1:0]   flags;        // [1]=notify_cpu, [0]=zero_copy_stream
        logic [7:0]   opcode;       // Engine-specific operation code
        asid_t        asid;         // Virtual address space identifier
        logic [47:0]  src_va;       // Source virtual address (or LBA / flow key)
        logic [47:0]  dst_va;       // Destination virtual address (or reply flow)
        logic [31:0]  length;       // Payload bytes / element count
        logic [47:0]  arg0;         // Immediate argument (e.g., SQL imm / order price)
    } task_desc_t;

    // -------------------------------------------------------------------------
    // Task Completion Notification (96 bits)
    // -------------------------------------------------------------------------
    typedef struct packed {
        task_id_t     task_id;
        pd_id_t       pd_id;
        engine_type_e engine;
        logic [3:0]   status;       // 0=OK, 1=FAULT_PERM, 2=FAULT_MEM, 3=CANCELLED
        logic [15:0]  exec_cycles;  // Measured execution cycles for telemetry
        logic [63:0]  result;       // Scalar result / checksum / match count
    } task_done_t;

    // -------------------------------------------------------------------------
    // Unified Memory Transaction Request & Response
    // -------------------------------------------------------------------------
    typedef enum logic [1:0] {
        MEM_OP_READ  = 2'b00,
        MEM_OP_WRITE = 2'b01,
        MEM_OP_FETCH = 2'b10,
        MEM_OP_AMO   = 2'b11
    } mem_op_e;

    typedef struct packed {
        logic [3:0]   src_id;       // Originating master ID
        pd_id_t       pd_id;        // Hardware-stamped Protection Domain
        asid_t        asid;         // Address Space ID for Sv39 translation
        mem_op_e      op;           // Read / Write / Instruction Fetch / Atomic
        logic         use_va;       // 1 = translate via Aether-MMU, 0 = physical bypass (M-mode)
        logic [39:0]  addr;         // 39b VA (zero-extended) or 40b PA
        logic [63:0]  wdata;        // 64-bit write data
        logic [7:0]   wstrb;        // Byte write strobes
    } mem_req_t;

    typedef struct packed {
        logic [3:0]   src_id;
        logic         fault;        // 1 = Hypervisor firewall deny OR MMU page fault
        logic [2:0]   fault_code;   // 1=CAP_DENY, 2=RANGE_FAULT, 3=PAGE_FAULT, 4=PERM_FAULT
        logic [63:0]  rdata;
    } mem_resp_t;

    // -------------------------------------------------------------------------
    // SmartNIC Parsed Packet Metadata (128 bits, attached alongside 512b beat)
    // -------------------------------------------------------------------------
    typedef enum logic [2:0] {
        PKT_ACT_DROP       = 3'd0,
        PKT_ACT_HOST_DMA   = 3'd1,
        PKT_ACT_NET2SCHED  = 3'd2,
        PKT_ACT_STOR_QUERY = 3'd3,
        PKT_ACT_FIN_EXEC   = 3'd4,
        PKT_ACT_FORWARD    = 3'd5
    } pkt_action_e;

    typedef struct packed {
        logic [31:0]  src_ip;
        logic [31:0]  dst_ip;
        logic [15:0]  src_port;
        logic [15:0]  dst_port;
        logic [7:0]   l4_proto;     // 6=TCP, 17=UDP
        logic [11:0]  vlan_id;
        logic         is_ipv4;
        logic         is_ipv6;
        logic         is_udp;
        logic         is_tcp;
        logic         is_roce;
        logic         csum_ok;
        logic         malformed;
        pd_id_t       pd_id;
        pkt_action_e  action;
    } pkt_meta_t;

endpackage
