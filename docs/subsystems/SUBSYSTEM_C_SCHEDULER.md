# Subsystem C: Aether-Sched Hardware-Native Task Scheduler

## Architectural Thesis
Host-mediated accelerator dispatch (even with optimized user-space rings like Coyote or CUDA streams) incurs 1.5-10 µs per task launch and serializes DAG dependency tracking on a host CPU core.

**Aether-Sched** moves complete DAG dependency resolution and multi-lane heterogeneous dispatch into dedicated FPGA RTL:
1. **O(1) Parallel Dependency Wakeup Matrix (`aether_dep_matrix.sv`)**: Each of `N_TASKS` slots holds a bitmask of unresolved parent dependencies. A single completion broadcast clears that parent bit across every waiting task in **1 clock cycle**, immediately promoting zero-dependency children to `READY`.
2. **6 Parallel Priority + EDF Engine Dispatch Lanes (`aether_ready_queue.sv`)**: Simultaneously dispatches ready tasks across `ENG_CPU`, `ENG_AI_VEC`, `ENG_CRYPTO`, `ENG_NET`, `ENG_STOR`, and `ENG_FIN` (up to 6 decisions/cycle = 2.4 Gdec/s @ 400 MHz).
3. **Multi-Producer & Nested Task Support (`aether_sched_top.sv`)**: Accepts submissions from Aether-RV64 (`X_AETHER`), Aether-NIC (`Net2Sched`), and accelerators spawning dynamic child DAG nodes.
4. **Formally Verified (`formal/scheduler/dep_matrix.sby`)**: SymbiYosys + Z3 proves zero premature execution (no task ever reaches `READY` or `RUNNING` while any parent dependency remains unresolved).
