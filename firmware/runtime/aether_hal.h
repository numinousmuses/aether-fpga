/* =============================================================================
 * AETHER Bare-Metal RV64 X_AETHER Hardware Accelerator HAL (aether_hal.h)
 *
 * Teaching Note:
 * Exposes single-cycle hardware task submission (`aether_submit`) and zero-
 * polling hardware synchronization (`aether_wait`) directly as inline RISC-V
 * `.insn r` custom-0 instructions — eliminating MMIO/PCIe driver overhead!
 * ============================================================================= */
#pragma once
#include <stdint.h>

static inline uint64_t aether_pack_cmd(
    uint32_t dep_mask, uint8_t engine, uint8_t prio, uint8_t opcode, uint16_t length
) {
    return ((uint64_t)length << 48) |
           ((uint64_t)opcode << 38) |
           ((uint64_t)(prio & 0x7) << 35) |
           ((uint64_t)(engine & 0x7) << 32) |
           (uint64_t)dep_mask;
}

/* 1-cycle direct hardware task launch to Subsystem C (Aether-Sched) */
static inline uint64_t aether_submit(uint64_t cmd_rs1, uint64_t arg_rs2) {
    uint64_t tid;
    __asm__ volatile (".insn r 0x0B, 0x0, 0x0, %0, %1, %2"
                      : "=r"(tid) : "r"(cmd_rs1), "r"(arg_rs2));
    return tid;
}

/* 1-cycle live completion bitmap read */
static inline uint64_t aether_poll(void) {
    uint64_t bmp;
    __asm__ volatile (".insn r 0x0B, 0x1, 0x0, %0, x0, x0" : "=r"(bmp));
    return bmp;
}

/* Zero-polling hardware barrier returning 64-bit accelerator result */
static inline uint64_t aether_wait(uint64_t tid) {
    uint64_t res;
    __asm__ volatile (".insn r 0x0B, 0x2, 0x0, %0, %1, x0"
                      : "=r"(res) : "r"(tid));
    return res;
}

/* Query hardware Protection Domain capabilities from Subsystem D (Aether-Hyp) */
static inline uint64_t aether_cap(void) {
    uint64_t caps;
    __asm__ volatile (".insn r 0x0B, 0x3, 0x0, %0, x0, x0" : "=r"(caps));
    return caps;
}
