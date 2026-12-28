# MIST-EP1: vector / SIMD RV32IMAC core

> **Status: research prototype.** What has been tested is in [tests.md](../tests.md).

The scalar core is the MIST-ES core with atomics; the vector unit is a module of its own, with a 32 × 128-bit register
file and four lanes of 32 bits. The instruction sets are described in the [README](../README.md).

## Microarchitecture

- **Scalar core** (`shared/mist_es/rtl/mist_es_core.sv`): one instruction at a time, a fetch and an execute cycle for most
  instructions. Memories are synchronous: address in one cycle, data in the next.
- **Hand-over:** an instruction for the vector unit takes the core from its execute state to `S_VEC`. The unit works from
  registers: the instruction and both scalar operands. It decodes in the first cycle, and answers in the second: the
  instruction traps, or the core goes on.
- **Arithmetic** then finishes in the background, in three stages: multiply, add or select, write. The next vector
  instruction arrives three cycles later at the earliest, when the results are in the register file. Only the last write
  of an instruction with `LMUL` = 2 can still be under way; an instruction that reads that register, or a mask, waits one cycle.
- **Loads, stores and scalar results** (`vmv.x.s`, `VDOT`, the element sum) keep the core in `S_VEC`. Loads and stores move one
  32-bit element per cycle.
- **Register file:** one write enable per element, so tail and masked-off elements are simply not written. Its form fits the
  LUT memory of FPGAs. The eight mask bits of `v0` have a copy in flip-flops.
- **Multipliers:** four, 32 × 32 bits, for the RVV and the custom instructions together.
- **Exceptions and interrupts:** an illegal instruction or a misaligned address is found before anything is written or
  accessed. Interrupts are taken between instructions, arithmetic in the background still finishes, so no instruction stops
  in the middle and `vstart` always reads 0.

| Instruction | Clock cycles |
| :--- | :---: |
| Scalar, most / load / multiply | 2 / 3 / 4 |
| Vector arithmetic, `LMUL` 1 or 2; `vsetvl` and the vector CSRs | 4 |
| `vle32.v`, `vse32.v`, `vlse32.v`, `vsse32.v`, n elements | 6 + n |
| `vmv.x.s`, `VMV.X.S` | 5 |
| `VDOT`, element sum | 7 |

## Files

```
rtl/mist_ep1_core.sv       scalar core and vector unit, connected
rtl/mist_ep1_vec.sv        vector unit
rtl/mist_ep1_vregfile.sv   32 × 128-bit vector register file
rtl/mist_ep1_soc.sv        SoC for the tests
rtl/files.sh               the list of RTL files, for the scripts
programs/rvv_rules.S       rules of RVV 1.0
```
