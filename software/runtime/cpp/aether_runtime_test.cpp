#include "aether_runtime.hpp"
#include <cassert>
#include <iostream>

int main() {
    using namespace aether;

    DagBuilder dag;
    auto t0 = dag.add_node(TaskDesc{.engine = EngineType::Stor, .opcode = 0, .src_va = 0x40, .length = 16});
    auto t1 = dag.add_node(TaskDesc{.engine = EngineType::AiVec, .src_va = 0x000003000002, .length = 10, .arg0 = 0x000005000004});
    auto t2 = dag.add_node(TaskDesc{.engine = EngineType::Crypto, .src_va = 0x1111, .arg0 = 0x2222});
    auto t3 = dag.add_node(TaskDesc{.priority = 7, .engine = EngineType::Net});

    dag.add_edge(t0, t1);
    dag.add_edge(t0, t2);
    dag.add_edge(t1, t3);
    dag.add_edge(t2, t3);

    assert(dag.nodes()[t3].dep_mask == ((1u << t1) | (1u << t2)));

    auto rpc = pack_hw_rpc_payload(dag.nodes()[t1]);
    assert(rpc[0] == 1);
    assert((rpc[1] & 0x7) == static_cast<uint8_t>(EngineType::AiVec));

    std::cout << "[cpp23] AETHER DagBuilder & HW-RPC packer tests PASSED ("
              << dag.nodes().size() << " DAG nodes verified).\n";
    return 0;
}
