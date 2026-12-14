(* =============================================================================
 * AETHER Parameterized Hardware Generator & DSE Explorer (OCaml / Hardcaml)
 *
 * Teaching Note (Why Hardcaml alongside SystemVerilog?):
 * SystemVerilog excels at hand-tuned structural datapaths and industry IP
 * integration. OCaml/Hardcaml excels at generating *families* of recursively
 * structured, statically type-checked hardware architectures for automated
 * Design-Space Exploration (DSE):
 *   1. `create_tree_priority_encoder`: Uses OCaml recursion to emit a strictly
 *      balanced O(log2 N) LUT6 binary reduction tree for N in {8, 16, 32, 64},
 *      avoiding linear carry-chain cascades in wide scheduler/TLB selectors.
 *   2. `create_dep_wakeup_matrix`: Emits parameterized N-task parallel O(1)
 *      dependency wakeup hardware for sweeping LUT vs capacity Pareto curves.
 * ============================================================================= *)
open Base
open Hardcaml
open Hardcaml.Signal

(* Recursively build a balanced O(log2 N) priority encoder returning (valid, idx) *)
let rec balanced_pri_enc (items : (Signal.t * Signal.t) list) : Signal.t * Signal.t =
  match items with
  | [] -> failwith "balanced_pri_enc: empty input list"
  | [ single ] -> single
  | _ ->
    let rec pair_up = function
      | [] -> []
      | [ x ] -> [ x ]
      | (v0, i0) :: (v1, i1) :: rest ->
        let v = v0 |: v1 in
        let i = mux2 v0 i0 i1 in
        (v, i) :: pair_up rest
    in
    balanced_pri_enc (pair_up items)

(* Generator 1: Parameterized O(log2 N) Balanced Priority Arbiter *)
let build_tree_arb_circuit ~n_req =
  let idx_w = Int.ceil_log2 n_req in
  let req = input "req" n_req in
  let leaves =
    List.init n_req ~f:(fun i ->
      (bit req i, of_int ~width:idx_w i))
  in
  let gnt_valid, gnt_idx = balanced_pri_enc leaves in
  let gnt_onehot = mux2 gnt_valid (binary_to_onehot gnt_idx) (zero n_req) in
  let outputs =
    [ output "gnt_valid" gnt_valid
    ; output "gnt_idx" gnt_idx
    ; output "gnt_onehot" gnt_onehot
    ]
  in
  Circuit.create_exn ~name:(Stdlib.Printf.sprintf "aether_hc_tree_arb_%d" n_req) outputs

(* Generator 2: Parameterized N-Task O(1) Parallel Dependency Wakeup Core *)
let build_dep_wakeup_circuit ~n_tasks =
  let id_w = Int.ceil_log2 n_tasks in
  let clk = input "clk" 1 in
  let rst_n = input "rst_n" 1 in
  let spec = Reg_spec.create ~clock:clk ~clear:(~:rst_n) () in

  let sub_valid = input "sub_valid" 1 in
  let sub_slot = input "sub_slot" id_w in
  let sub_dep_mask = input "sub_dep_mask" n_tasks in
  let done_valid = input "done_valid" 1 in
  let done_id = input "done_id" id_w in

  let done_clear = mux2 done_valid (binary_to_onehot done_id) (zero n_tasks) in
  let sub_onehot = mux2 sub_valid (binary_to_onehot sub_slot) (zero n_tasks) in

  let ready_bits =
    List.init n_tasks ~f:(fun i ->
      let is_sub = bit sub_onehot i in
      let dep_q = wire n_tasks in
      let next_dep = mux2 is_sub sub_dep_mask (dep_q &: ~:done_clear) in
      dep_q <== reg spec next_dep;
      dep_q ==: zero n_tasks)
  in
  let ready_vec = concat_lsb ready_bits in
  Circuit.create_exn
    ~name:(Stdlib.Printf.sprintf "aether_hc_dep_wakeup_%d" n_tasks)
    [ output "ready_vec" ready_vec ]

let emit_verilog ~out_dir circuit =
  let fname = Stdlib.Filename.concat out_dir (Circuit.name circuit ^ ".v") in
  let oc = Stdlib.open_out fname in
  Rtl.output ~output_mode:(To_channel oc) Verilog circuit;
  Stdlib.close_out oc;
  Stdlib.Printf.printf "[hardcaml] Emitted %s\n%!" fname

let () =
  let argv = Sys.get_argv () in
  let out_dir = if Array.length argv > 1 then argv.(1) else "generated" in
  (try Unix.mkdir out_dir 0o755 with _ -> ());
  List.iter [ 8; 16; 32 ] ~f:(fun n ->
    emit_verilog ~out_dir (build_tree_arb_circuit ~n_req:n));
  List.iter [ 16; 32 ] ~f:(fun n ->
    emit_verilog ~out_dir (build_dep_wakeup_circuit ~n_tasks:n))
