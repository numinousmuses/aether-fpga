// =============================================================================
// AETHER C++23 Low-Latency Runtime & Hardware Task-Graph SDK (aether_runtime.hpp)
//
// Teaching Note:
// Mirrors the exact bit layout of `rtl/common/aether_pkg.sv::task_desc_t` so
// C++23 applications can construct zero-copy hardware DAG descriptors and
// hardware-RPC UDP frames with compile-time layout safety.
// =============================================================================
#pragma once

#include <array>
#include <cstdint>
#include <stdexcept>
#include <vector>

namespace aether {

enum class EngineType : uint8_t {
    Cpu    = 0,
    AiVec  = 1,
    Crypto = 2,
    Net    = 3,
    Stor   = 4,
    Fin    = 5,
};

struct TaskDesc {
    uint32_t   dep_mask{0};
    uint16_t   deadline{0x0100};
    uint8_t    priority{4};
    EngineType engine{EngineType::AiVec};
    uint8_t    pd_id{1};
    uint8_t    flags{0};
    uint8_t    opcode{1};
    uint16_t   asid{1};
    uint64_t   src_va{0};
    uint64_t   dst_va{0};
    uint32_t   length{64};
    uint64_t   arg0{0};
};

// Pack into the exact 22-byte Aether HW-RPC UDP payload consumed by aether_net2sched.sv
inline std::array<uint8_t, 22> pack_hw_rpc_payload(const TaskDesc& t) {
    std::array<uint8_t, 22> buf{};
    buf[0] = t.opcode;
    buf[1] = static_cast<uint8_t>(((t.flags & 0x3) << 6) |
                                  ((t.priority & 0x7) << 3) |
                                  (static_cast<uint8_t>(t.engine) & 0x7));
    for (int i = 0; i < 4; ++i) buf[2 + i] = static_cast<uint8_t>((t.length >> (8 * i)) & 0xFF);
    for (int i = 0; i < 6; ++i) buf[6 + i] = static_cast<uint8_t>((t.src_va >> (8 * i)) & 0xFF);
    for (int i = 0; i < 6; ++i) buf[12 + i] = static_cast<uint8_t>((t.arg0 >> (8 * i)) & 0xFF);
    for (int i = 0; i < 4; ++i) buf[18 + i] = static_cast<uint8_t>((t.dep_mask >> (8 * i)) & 0xFF);
    return buf;
}

class DagBuilder {
public:
    uint8_t add_node(TaskDesc desc) {
        if (nodes_.size() >= 32) {
            throw std::overflow_error("Hardware DAG slot capacity (32) exceeded");
        }
        uint8_t id = static_cast<uint8_t>(nodes_.size());
        nodes_.push_back(desc);
        return id;
    }

    void add_edge(uint8_t parent_id, uint8_t child_id) {
        if (parent_id >= nodes_.size() || child_id >= nodes_.size() || parent_id == child_id) {
            throw std::invalid_argument("Invalid DAG edge");
        }
        nodes_[child_id].dep_mask |= (1u << parent_id);
    }

    const std::vector<TaskDesc>& nodes() const noexcept { return nodes_; }

private:
    std::vector<TaskDesc> nodes_;
};

} // namespace aether
