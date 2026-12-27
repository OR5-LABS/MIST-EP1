# MIST-EP1: vector / SIMD RV32IMAC core

> **Status: research prototype.** What has been tested is in [tests.md](../tests.md).

A multi-cycle scalar core (no pipeline hazards) with a 32 × 128-bit vector register file and a 4-lane (4 × int32)
datapath. The instruction sets are described in the [README](../README.md).

## Microarchitecture

- States: `FETCH → EXEC → {LOAD | MD | AMO | vector states} → FETCH`. One instruction at a time.
- Custom vector arithmetic and RVV arithmetic at `LMUL` = 1 finish in `EXEC`. At `LMUL` = 2 the second register of the
  group takes one more cycle (`S_VARITH2`).
- Vector loads and stores move one 32-bit element per cycle through the scalar memory port.
- The decoder accepts exactly the instructions that exist. Everything else in the vector opcodes is an illegal instruction, so
  software cannot get a wrong result from an instruction that is missing.
- No instruction stops in the middle: a misaligned address is found before the first access, the core has no other access
  faults and no interrupt inputs. `vstart` therefore always reads 0.

## Files

```
rtl/mist_ep1_vregfile.sv   32 × 128-bit vector register file
rtl/mist_ep1_valu.sv       custom SIMD operations
rtl/mist_ep1_core.sv       multi-cycle scalar and vector FSM, RVV lanes
rtl/mist_ep1_soc.sv        SoC wrapper
programs/rvv_rules.S       rules of RVV 1.0
```

The scalar leaf cells are in `shared/three_sipp_esr/rtl`.
