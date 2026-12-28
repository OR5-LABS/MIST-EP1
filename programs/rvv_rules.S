// rvv_rules.S - the RVV 1.0 rules for the instructions that MIST-EP1 has, and the custom vector
// instructions. tohost = 1 when all checks pass, else bit n+1 is set for each check n that failed.
    .option norvc
#ifdef REFERENCE                  // for a reference simulator without the custom instructions, with 256 KB of memory:
    .equ M, 0x80031000            // checks of them, and of legal RVV instructions that MIST-EP1 does not have, are left out
#else
    .equ M, 0x80000100            // memory for vectors
#endif
    .equ OLD, 0x5A5A5A5A
.macro FAIL n
    li   t5, 1 << (\n + 1)
    or   s11, s11, t5
.endm
.macro CHECK n, reg, val
    li   t5, \val
    beq  \reg, t5, 77f
    FAIL \n
77:
.endm
.macro VS4 n, reg, a, b, c, d     // register \reg holds these four words
    li   t0, M + 0x200
#ifdef REFERENCE
    csrr t2, vl
    csrr t3, vtype
    vsetivli x0, 4, e32, m1, ta, ma
    vse32.v v\reg, (t0)
    vsetvl x0, t2, t3
#else
    .insn r 0x0B, 5, 0, x0, t0, x\reg       // VSTORE
#endif
    lw   t1, 0(t0)
    CHECK \n, t1, \a
    lw   t1, 4(t0)
    CHECK \n, t1, \b
    lw   t1, 8(t0)
    CHECK \n, t1, \c
    lw   t1, 12(t0)
    CHECK \n, t1, \d
.endm
.macro VL4 reg, addr
    li   t0, \addr
#ifdef REFERENCE
    csrr t2, vl
    csrr t3, vtype
    vsetivli x0, 4, e32, m1, ta, ma
    vle32.v v\reg, (t0)
    vsetvl x0, t2, t3
#else
    .insn r 0x0B, 4, 0, x\reg, t0, x0       // VLOAD
#endif
.endm
.macro TRAPS n, cause, code       // \code must trap once with \cause
    li   s5, 0
    li   s6, 0
    \code
    CHECK \n, s5, 1
    CHECK \n, s6, \cause
.endm
.macro INIT                       // v1 = 1..4, v2 = 5..8, v4 = 11..14, v5 = 15..18, v6 = v7 = old, v0 = mask 0b01010101
    VL4 1, M
    VL4 2, M + 16
    VL4 4, M + 32
    VL4 5, M + 48
    VL4 6, M + 64
    VL4 7, M + 64
    VL4 0, M + 80
.endm
    .section .text.init, "ax"
    .globl _start
_start:
    li   s11, 0
    la   t0, trap
    csrw mtvec, t0
    li   t0, 0x600                // mstatus.VS
    csrs mstatus, t0
    li   s1, M
    li   t0, 1
    mv   t1, s1
1:  sw   t0, 0(t1)
    addi t0, t0, 1
    addi t1, t1, 4
    li   t2, 9
    bltu t0, t2, 1b
    li   t0, 11
1:  sw   t0, 0(t1)
    addi t0, t0, 1
    addi t1, t1, 4
    li   t2, 19
    bltu t0, t2, 1b
    li   t0, OLD
    sw   t0, 0(t1)
    sw   t0, 4(t1)
    sw   t0, 8(t1)
    sw   t0, 12(t1)
    li   t0, 0x55
    sw   t0, 16(t1)
    sw   x0, 20(t1)
    sw   x0, 24(t1)
    sw   x0, 28(t1)

    // 0: vl: AVL, VLMAX with rs1 = x0, unchanged with rd = rs1 = x0
    li   a1, 3
    vsetvli a0, a1, e32, m1, ta, ma
    CHECK 0, a0, 3
    vsetvli x0, x0, e32, m1, ta, ma
    vsetivli a2, 9, e32, m1, ta, ma
    CHECK 0, a2, 4
    vsetvli a0, x0, e32, m1, ta, ma
    CHECK 0, a0, 4
    vsetvli a0, x0, e32, m2, ta, ma
    CHECK 0, a0, 8
    vsetivli x0, 5, e32, m2, ta, ma
    vsetvli x0, x0, e32, m2, ta, ma
    csrr a0, vl
    CHECK 0, a0, 5
    // 1: vtype, vl and vlenb are readable; vsetvl
    csrr a0, vtype
    CHECK 1, a0, 0xd1
    csrr a0, vlenb
    CHECK 1, a0, 16
    csrwi vcsr, 5
    csrr a0, vxrm
    CHECK 1, a0, 2
    csrr a0, vxsat
    CHECK 1, a0, 1
    csrwi vxrm, 1
    csrwi vxsat, 0
    csrr a0, vcsr
    CHECK 1, a0, 2
    li   a1, 6
    li   a2, 0xd1
    vsetvl a0, a1, a2
    CHECK 1, a0, 6
    // 2: a vtype that is not supported sets vill and vl = 0, and vector instructions trap
.macro BAD e, m
    li   a1, 4
    vsetvli a0, a1, \e, \m, ta, ma
    CHECK 2, a0, 0
    csrr a0, vtype
    CHECK 2, a0, 0x80000000
.endm
#ifndef REFERENCE
    BAD e8, m1
    BAD e16, m1
    BAD e32, m4
    BAD e32, m8
#endif
    BAD e64, m1
    BAD e32, mf2
    TRAPS 2, 2, "vadd.vv v6, v1, v2"
    vsetivli x0, 4, e32, m1, ta, ma
    vsetvli x0, x0, e32, m2, ta, ma       // vl cannot be kept: VLMAX changes
    csrr a0, vtype
    CHECK 2, a0, 0x80000000
    // 3: tail and mask are undisturbed, vl = 3 and vl = 0
    vsetivli x0, 3, e32, m1, tu, mu
    INIT
    vadd.vv v6, v1, v2
    VS4  3, 6, 6, 8, 10, OLD
    INIT
    vmul.vv v6, v1, v2, v0.t
    VS4  3, 6, 5, OLD, 21, OLD
    INIT
    vmacc.vv v4, v1, v2, v0.t
    VS4  3, 4, 16, 12, 34, 14
    vsetivli x0, 0, e32, m1, tu, mu
    INIT
    vadd.vv v6, v1, v2
    vle32.v v7, (s1)
    VS4  3, 6, OLD, OLD, OLD, OLD
    VS4  3, 7, OLD, OLD, OLD, OLD
    // 4: LMUL = 2
    vsetivli x0, 7, e32, m2, tu, mu
    INIT
    vle32.v v6, (s1)
    VS4  4, 6, 1, 2, 3, 4
    VS4  4, 7, 5, 6, 7, OLD
    INIT
    vadd.vv v6, v4, v4, v0.t
    VS4  4, 6, 22, OLD, 26, OLD
    VS4  4, 7, 30, OLD, 34, OLD
    li   t0, 0xA5                 // a mask with different bits for the second register of the group
    sw   t0, 0x1F0(s1)
    sw   x0, 0x1F4(s1)
    sw   x0, 0x1F8(s1)
    sw   x0, 0x1FC(s1)
    vsetivli x0, 8, e32, m2, tu, mu
    INIT
    VL4  0, M + 0x1F0
    vadd.vv v6, v4, v4, v0.t
    VS4  4, 6, 22, OLD, 26, OLD
    VS4  4, 7, OLD, 32, OLD, 36
    vsetivli x0, 7, e32, m2, tu, mu
    TRAPS 4, 2, "vadd.vv v5, v4, v4"
    TRAPS 4, 2, "vadd.vv v6, v1, v4"
    TRAPS 4, 2, "vle32.v v7, (s1)"
    // 5: a compare writes one bit per element and leaves the others
    vsetivli x0, 3, e32, m1, tu, mu
    INIT
    li   a0, 3
    vmv.v.x v2, a0
    vmseq.vv v6, v1, v2
    VS4  5, 6, 0x5A5A5A5C, OLD, OLD, OLD
    INIT
    vmseq.vv v6, v1, v1, v0.t
    VS4  5, 6, 0x5A5A5A5F, OLD, OLD, OLD
    vsetivli x0, 8, e32, m2, tu, mu
    INIT
    vmseq.vv v6, v4, v4
    VS4  5, 6, 0x5A5A5AFF, OLD, OLD, OLD
    VS4  5, 7, OLD, OLD, OLD, OLD
    // 6: masked loads and stores touch the active elements only
    vsetivli x0, 4, e32, m1, tu, mu
    INIT
    vle32.v v6, (s1), v0.t
    VS4  6, 6, 1, OLD, 3, OLD
    addi a1, s1, 0x100
    VL4 3, M + 64
    vse32.v v3, (a1)
    vse32.v v1, (a1), v0.t
    lw   a0, 0(a1)
    CHECK 6, a0, 1
    lw   a0, 4(a1)
    CHECK 6, a0, OLD
    lw   a0, 8(a1)
    CHECK 6, a0, 3
    // 7: merges and moves
    INIT
    vmerge.vvm v6, v2, v1, v0
    VS4  7, 6, 1, 6, 3, 8
    INIT
    li   a0, 99
    vmerge.vxm v6, v2, a0, v0
    VS4  7, 6, 99, 6, 99, 8
    INIT
    vmv.v.v v6, v2
    VS4  7, 6, 5, 6, 7, 8
    vmv.v.x v6, a0
    VS4  7, 6, 99, 99, 99, 99
    vmv.x.s a0, v2
    CHECK 7, a0, 5
#ifndef REFERENCE
    // 8: instructions that do not exist here trap
    INIT
    TRAPS 8, 2, "vrsub.vx v6, v1, a0"
    TRAPS 8, 2, "vminu.vx v6, v1, a0"
    TRAPS 8, 2, "vmin.vv v6, v1, v2"
    TRAPS 8, 2, "vmulh.vv v6, v1, v2"
    TRAPS 8, 2, "vmulh.vx v6, v1, a0"
    TRAPS 8, 2, "vmacc.vx v6, a0, v1"
    TRAPS 8, 2, "vnmsub.vx v6, a0, v1"
    TRAPS 8, 2, "vnmsac.vv v6, v1, v2"
    TRAPS 8, 2, "vle8.v v6, (s1)"
    li   a1, 6                    // a stride that is not a multiple of 4
    TRAPS 8, 2, "vlse32.v v6, (s1), a1"
    TRAPS 8, 2, "vsse32.v v6, (s1), a1"
    TRAPS 8, 2, "vlseg2e32.v v6, (s1)"
    TRAPS 8, 2, "vlse16.v v6, (s1), x0"
    TRAPS 8, 2, "vluxei32.v v6, (s1), v1"
    TRAPS 8, 2, "vle32ff.v v6, (s1)"
    TRAPS 8, 2, "vredsum.vs v6, v1, v2"
    TRAPS 8, 2, "vsadd.vv v6, v1, v2"
    TRAPS 8, 2, ".word 0x0004a507"           // flw
    TRAPS 8, 2, ".insn r 0x0B, 0, 3, x6, x1, x2"
    TRAPS 8, 2, ".insn r 0x0B, 0, 4, x6, x1, x2"
    VS4  8, 6, OLD, OLD, OLD, OLD
    // 9: misaligned vector accesses trap and access nothing
    addi a1, s1, 2
    TRAPS 9, 4, "vle32.v v6, (a1)"
    CHECK 9, s7, M + 2                        // mtval: the address
    addi a1, s1, 6
    TRAPS 9, 6, "vse32.v v1, (a1)"
    CHECK 9, s7, M + 6
    addi a1, s1, 2
    TRAPS 9, 4, ".insn r 0x0B, 4, 0, x6, a1, x0"
    TRAPS 9, 6, ".insn r 0x0B, 5, 0, x0, a1, x1"
    VS4  9, 6, OLD, OLD, OLD, OLD
    lw   a0, 0(s1)
    CHECK 9, a0, 1
    // 10: custom instructions reach all 32 registers
    INIT
    VL4 1, M
    VL4 9, M + 16
    .insn r 0x0B, 0, 0, x14, x9, x9          // VADD v14, v9, v9
    VS4  10, 14, 10, 12, 14, 16
    VS4  10, 1, 1, 2, 3, 4
    VS4  10, 6, OLD, OLD, OLD, OLD
#endif
    // 11: scalar encodings that do not exist trap
    TRAPS 11, 2, ".insn i 0x03, 3, a0, s1, 0"
    TRAPS 11, 2, ".insn s 0x23, 3, a0, 1(s1)"
    TRAPS 11, 2, "csrr a0, 0x5C0"
    TRAPS 11, 2, ".insn r 0x33, 1, 0x20, a0, s1, s1"
    addi a1, s1, 2
#ifndef REFERENCE
    TRAPS 11, 6, "amoadd.w a0, a0, (a1)"
#endif
    // 13: subtract, minimum, multiply high, multiply-subtract, and a scalar first operand
    vsetivli x0, 4, e32, m1, tu, mu
    INIT
    li   a0, 0xFFFFFFFE
    vsub.vv v6, v1, v2                      // vs2 is the first operand of the subtraction
    VS4  13, 6, -4, -4, -4, -4
    vadd.vx v6, v1, a0
    VS4  13, 6, -1, 0, 1, 2
    vsub.vx v7, v1, a0
    VS4  13, 7, 3, 4, 5, 6
    vminu.vv v3, v6, v1                     // unsigned: -1 is the largest value
    VS4  13, 3, 1, 0, 1, 2
    vmul.vx v3, v2, a0
    VS4  13, 3, -10, -12, -14, -16
    vmulhu.vx v3, v2, a0
    VS4  13, 3, 4, 5, 6, 7
    vnmsac.vx v4, a0, v2                    // vd - x * vs2 = 11 + 2 * 5 ..
    VS4  13, 4, 21, 24, 27, 30
    vsetivli x0, 7, e32, m2, tu, mu
    INIT
    li   a0, 3
    vnmsac.vx v6, a0, v4, v0.t
    VS4  13, 6, OLD - 33, OLD, OLD - 39, OLD
    VS4  13, 7, OLD - 45, OLD, OLD - 51, OLD
    TRAPS 13, 2, "vmulhu.vx v6, v1, a0"
    TRAPS 13, 2, "vsub.vv v6, v4, v1"
    vsub.vx v6, v4, a1                      // an odd scalar register number is no register group
    // 14: strided loads and stores: forward, backward, zero stride, masked, LMUL = 2; high half of a product
    vsetivli x0, 3, e32, m1, tu, mu
    INIT
    li   a1, 8
    vlse32.v v6, (s1), a1
    VS4  14, 6, 1, 3, 5, OLD
    li   a1, -4
    addi a2, s1, 12
    vlse32.v v6, (a2), a1
    VS4  14, 6, 4, 3, 2, OLD
    vlse32.v v7, (a2), x0
    VS4  14, 7, 4, 4, 4, OLD
    li   a0, 0x80000001
    vmv.v.x v3, a0
    vmulhu.vv v6, v3, v2
    VS4  14, 6, 2, 3, 3, OLD
    vsetivli x0, 7, e32, m2, tu, mu
    INIT
    li   a1, 8
    vlse32.v v6, (s1), a1, v0.t
    VS4  14, 6, 1, OLD, 5, OLD
    VS4  14, 7, 11, OLD, 15, OLD
    addi a2, s1, 0x140
    VL4  8, M + 64
    VL4  9, M + 64
    vse32.v v8, (a2)
    li   a1, 4
    vsse32.v v4, (a2), a1, v0.t
    li   a1, 12
    addi a3, s1, 0x180
    vsse32.v v4, (a3), a1
    lw   a0, 0(a2)
    CHECK 14, a0, 11
    lw   a0, 4(a2)
    CHECK 14, a0, OLD
    lw   a0, 24(a2)
    CHECK 14, a0, 17
    lw   a0, 12(a3)
    CHECK 14, a0, 12
    lw   a0, 72(a3)
    CHECK 14, a0, 17
    TRAPS 14, 2, "vlse32.v v7, (s1), a1"
    TRAPS 14, 2, "vmulhu.vv v6, v1, v4"
#ifndef REFERENCE
    addi a2, s1, 2                          // the reference simulator may support misaligned elements
    TRAPS 14, 4, "vlse32.v v6, (a2), a1"
#endif
#ifndef REFERENCE
    // 15: arithmetic finishes in the background; an instruction directly after one with LMUL 2 must see its last write:
    // the mask of vmseq.vv, and the second register of the group
    INIT
    vsetivli x0, 8, e32, m2, ta, ma
    .insn r 0x0B, 3, 0, x0, x0, x0          // VXOR: v0 = 0
    nop
    nop
    nop
    vmseq.vv v0, v4, v4                     // all eight elements equal
    vadd.vv v6, v4, v4, v0.t
    VS4 15, 6, 22, 24, 26, 28
    VS4 15, 7, 30, 32, 34, 36
    vadd.vv v6, v4, v4
    vsub.vv v6, v6, v4                      // = v4, v5
    .insn r 0x0B, 0, 0, x10, x7, x7         // VADD: v10 = v7 + v7
    VS4 15, 10, 30, 32, 34, 36
    VS4 15, 7, 15, 16, 17, 18
#endif
    // 12: with mstatus.VS = 0 RVV instructions trap
    li   t0, 0x600
    csrc mstatus, t0
    TRAPS 12, 2, "vadd.vv v6, v1, v2"
    TRAPS 12, 2, "vsetivli a0, 4, e32, m1, ta, ma"
    TRAPS 12, 2, "csrr a0, vl"
    csrs mstatus, t0

    // 16: an instruction that changes the vector state sets mstatus.VS to Dirty, and SD
.macro DIRTY code
    li   t0, 0x600
    csrc mstatus, t0
    li   t0, 0x200                // Initial
    csrs mstatus, t0
    li   t1, 0x80000600
    csrr t2, mstatus
    and  t2, t2, t1
    CHECK 16, t2, 0x200
    \code
    csrr t2, mstatus
    and  t2, t2, t1
    CHECK 16, t2, 0x80000600
.endm
    DIRTY "vsetivli x0, 4, e32, m1, ta, ma"
    DIRTY "vadd.vv v6, v1, v2"
    DIRTY "vmseq.vv v6, v1, v2"
    DIRTY "vmv.v.x v6, a0"
    DIRTY "vle32.v v6, (s1)"
    DIRTY "vlse32.v v6, (s1), x0"
    DIRTY "csrwi vxrm, 1"
#ifndef REFERENCE
    DIRTY ".insn r 0x0B, 0, 0, x6, x1, x2"      // VADD
    DIRTY ".insn r 0x0B, 4, 0, x6, s1, x0"      // VLOAD
#endif

#ifdef REFERENCE
    li   t0, 0x80030000
    sw   s11, 0(t0)
    li   t1, 1
    sw   t1, 12(t0)
#endif
    li   t0, 0x20000000
    li   t1, 1
    beqz s11, 1f
    mv   t1, s11
1:  sw   t1, 0(t0)
2:  j    2b

    .balign 4
trap:
    addi s5, s5, 1
    csrr s6, mcause
    csrr s7, mtval
    csrr t6, mepc
    addi t6, t6, 4
    csrw mepc, t6
    mret
