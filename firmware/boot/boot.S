# =============================================================================
# AETHER Bare-Metal RV64 Bootloader & Trap Vector (firmware/boot/boot.S)
#
# Teaching Note:
# Boots Aether-RV64 in Machine Mode (M-mode), installs the trap handler into
# `mtvec`, initializes the stack pointer, verifies hardware capabilities via
# `aether.cap`, and jumps to the autonomous platform control runtime (`main`).
# =============================================================================
.section .text.boot
.globl _start
_start:
    # 1. Install machine trap handler
    la      t0, aether_trap_vector
    csrw    mtvec, t0

    # 2. Initialize stack pointer at top of 64 KiB on-chip scratchpad
    li      sp, 0x00010000

    # 3. Query active Protection Domain capability bitmask via custom X_AETHER
    #    Encoding: aether.cap a0, zero (opcode=0x0B, funct3=3, rd=x10, rs1=x0)
    .word   0x0000350B

    # 4. Jump to C/Rust autonomous control plane entry
    call    aether_main

_halt:
    j       _halt

.align 4
aether_trap_vector:
    csrr    t0, mcause
    csrr    t1, mepc
    addi    t1, t1, 4
    csrw    mepc, t1
    mret
