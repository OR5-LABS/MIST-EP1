# MIST-EP1: RV32IMAC core with a subset of RVV 1.0 and custom SIMD instructions

> Tests and results: [tests.md](../tests.md).

The scalar core is the MIST-ES core with atomics; the vector unit is a module of its own, with a 32 × 128-bit register
file and four lanes of 32 bits. The instruction sets are at the end of this document.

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
| `vle32.v`, `vse32.v`, `vlse32.v`, `vsse32.v`, n elements (n > 0) | 6 + n |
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

## RVV 1.0 subset

`VLEN` = 128. Element width 32 bits, `LMUL` 1 (up to 4 elements) or 2 (up to 8 elements, even register numbers).

| Instructions | Notes |
| :--- | :--- |
| `vsetvli`, `vsetivli`, `vsetvl` | Any other element width or `LMUL` sets `vill`, and `vl` = 0 |
| `vle32.v`, `vse32.v` | Unit-stride, may be masked; the address must be a multiple of 4 |
| `vlse32.v`, `vsse32.v` | Strided, may be masked; address and stride must be multiples of 4, another stride is an illegal instruction |
| `vadd.vv`, `vadd.vx`, `vsub.vv`, `vsub.vx`, `vminu.vv`, `vmseq.vv` | May be masked |
| `vmul.vv`, `vmul.vx`, `vmulhu.vv`, `vmulhu.vx`, `vmacc.vv`, `vnmsac.vx` | May be masked. One multiplier per lane serves all of them |
| `vmerge.vvm`, `vmerge.vxm`, `vmv.v.v`, `vmv.v.x`, `vmv.x.s` | |
| CSRs `vl`, `vtype`, `vlenb`, `vstart`, `vcsr`, `vxrm`, `vxsat` | `vstart` is always 0; the last three are storage only, for system software |

All other vector instructions raise an illegal-instruction exception, and so do the ones above while `vill` is set or
`mstatus.VS` is 0. Software must set `mstatus.VS` before it uses them. Tail and masked-off elements keep their value.
`misa.V` reads 0. Write vector code with intrinsics or in assembly, and compile with `-fno-tree-vectorize`.

## Custom SIMD instructions (custom-0, `0x0B`)

They work on all four elements of any vector register `v0` to `v31`, whatever `vl` and `mstatus.VS` say.

| funct3 | Mnemonic | Operation | Description |
| :---: | :--- | :--- | :--- |
| `0x0` | `VADD.VV vd, vs1, vs2` | `vd[i] = vs1[i] + vs2[i]` | 4-lane parallel integer 32-bit addition |
| `0x1` | `VSUB.VV vd, vs1, vs2` | `vd[i] = vs1[i] - vs2[i]` | 4-lane parallel integer 32-bit subtraction |
| `0x2` | `VMUL.VV vd, vs1, vs2` | `vd[i] = vs1[i] * vs2[i]` | 4-lane parallel integer 32-bit multiplication (low) |
| `0x3` | `VXOR.VV vd, vs1, vs2` | `vd[i] = vs1[i] ^ vs2[i]` | 4-lane parallel bitwise XOR |
| `0x4` | `VLOAD vd, (rs1)` | `vd = M[rs1 .. rs1+15]` | 128-bit vector memory load (4 × 32-bit burst) |
| `0x5` | `VSTORE vs2, (rs1)` | `M[rs1 .. rs1+15] = vs2` | 128-bit vector memory store (4 × 32-bit burst) |
| `0x6` | `VDOT rd, vs1, vs2` | `rd = Σ (vs1[i] * vs2[i])` | Dot product of the 4 lanes, low 32 bits |
| `0x7` | `VMV.X.S rd, vs1` | `rd = vs1[0]` | Extract lane 0 scalar to general-purpose register |

The table is for `funct7` = 0. `funct7` = 1: `0x0` AND, `0x1` OR, `0x2` signed minimum, `0x3` signed maximum, `0x6` sum of the
elements of `vs1`. `funct7` = 2: `0x0` shift left, `0x1` logical and `0x2` arithmetic shift right, `0x3` unsigned minimum. All other
codes are illegal. The address of `VLOAD` and `VSTORE` must be a multiple of 4.

## Memory map of the test SoC

| Address Range | Size | Target / Device | Access | Description |
| :--- | :---: | :--- | :---: | :--- |
| `0x0000_0000 – 0x0000_7FFF` | 32 KB | **IMEM** | R/X | Instruction memory, readable as data |
| `0x2000_0000` | 4 B | **tohost** | W | Test verdict, for simulation |
| `0x8000_0000 – 0x8000_7FFF` | 32 KB | **DRAM** | R/W | Data memory |
