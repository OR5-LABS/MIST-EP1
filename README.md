<div align="center">

# MIST-EP1

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV32IMAC-green" alt="ISA"/>
  <img src="https://img.shields.io/badge/Extensions-Zicsr%20%2B%20Vector-purple" alt="Extensions"/>
  <img src="https://img.shields.io/badge/Architecture-SIMD%20%2F%20Vector-blue" alt="Architecture"/>
  <img src="https://img.shields.io/badge/License-MIT-green" alt="License"/>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-brightgreen?logo=google-chrome" alt="Visit or5.org"/></a>
</p>

</div>

A compact **RV32IMAC** core with a vector unit, for linear algebra, signal processing and other data-parallel work on FPGA soft-cores and embedded edge systems.

![diagram](diagram.svg)

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC_Zicsr_Zifencei_Zicntr`, a subset of the vector extension, and custom SIMD instructions |
| **Microarchitecture** | Multi-cycle FSM, non-pipelined, deterministic |
| **Vector Engine** | 4-lane × 32-bit (128-bit) integer SIMD datapath |
| **Vector Registers** | 32 × 128-bit vector register file |
| **Vector Instructions** | RVV 1.0 subset and SIMD instructions in the custom-0 opcode (`0x0B`) |
| **Privilege Modes** | Machine (M) |
| **Bus Interfaces** | Separate instruction and data ports, read data in the same cycle; no interrupt inputs |
| **Debug** | Simple debug port (`-DRISCV_DEBUG`): halt, resume, register and CSR access |
| **Target FPGA** | Digilent Arty A7-100T |

---

## Features

- **RVV 1.0 subset** for 32-bit elements that behaves as the specification says; every other vector instruction traps
- **Misaligned loads and stores** of the scalar unit complete in hardware as two memory accesses, without a trap
- **Plain SystemVerilog** without proprietary IP

---

## Performance

Measured before the vector instructions `vadd.vx`, `vsub`, `vminu.vv`, `vmul.vx`, `vmulhu`, `vnmsac.vx`, `vlse32.v` and `vsse32.v` were added, on a Digilent Arty A7-100T, code and data in on-chip block RAM, GCC 14.2.0. CoreMark uses the unmodified EEMBC sources and runs for more than 10 seconds; Dhrystone is built without inlining. Both are scalar programs and do not use the vector unit.

| Benchmark | 40 MHz |
| :--- | :---: |
| CoreMark, `rv32im` | **1.842 CoreMark/MHz**, 73.7 CoreMark |
| Dhrystone 2.1 | **0.752 DMIPS/MHz**, 30.1 DMIPS |

Board logs and the steps to reproduce the scores: [fpga/arty_bench/](fpga/arty_bench/).

---

## FPGA Implementation

Without the instructions named above. Core only, placed and routed with AMD Vivado 2023.2 for the Artix-7 `xc7a100tcsg324-1` (slowest speed grade).

| | |
| :--- | :---: |
| Clock (timing met) | 40 MHz |
| LUTs | 10,463 |
| Registers | 4,943 |
| DSP blocks | 48 |
| Block RAM | 0 |

---

## Verification

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests (`riscv-arch-test`, Sail reference), without the six vector CSR tests | **145 / 145** |
| Random programs with vector instructions compared with Spike | 4,000,000 instructions, 0 differences |
| Upstream `riscv-tests` for RV32IMAC and machine mode | 76 / 78; the others test triggers and memory protection |
| Custom SIMD operations against a reference | 2,040,000 results, 0 wrong |

Details: [tests.md](tests.md).

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.018 or later | Cycle-accurate RTL simulation |
| **Icarus Verilog** | 12.0 or later | RVFI check, co-simulation |
| **Python** | 3.10 or later | Test-program builders and co-simulation |
| **RISC-V GCC** | 13.0 or later (`riscv-none-elf-*` or `riscv64-unknown-elf-*`) | Compiling test programs; needs vector support (`zve32x`) |

Set `RISCV_TC=/path/to/toolchain/bin` to point at a non-`PATH` toolchain.

---

## Build & Test

```bash
./build.sh sim        # scalar smoke, vector smoke, and RVV 1.0 tests
./build.sh rvfi       # RVFI self-check (use 'neg' for negative control)
./build.sh cosim      # co-simulate scalar instructions against golden ISA model
./build.sh clean      # remove build and simulation artifacts
./run_vector.sh       # RVV rules, traps, custom SIMD operations
./run_debug.sh        # debug port test
./run_negative.sh     # deliberate fault and corruption control detection
./run_tests.sh        # full regression battery checked against tests/expected.txt
```

`make` runs the smoke test; `make help` lists the shortcuts for the other scripts.

---

## Vector Instruction Set

### RVV 1.0 Subset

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
Because this is a subset, `misa.V` is not set, and compilers must not vectorise on their own for this core.

### Custom-0 Packed-SIMD Instructions (`opcode = 0x0B`)

They work on all four elements of any vector register `v0` to `v31`, whatever `vl` and `mstatus.VS` say.

| funct3 | Mnemonic | Operation | Description |
| :---: | :--- | :--- | :--- |
| `0x0` | `VADD.VV vd, vs1, vs2` | `vd[i] = vs1[i] + vs2[i]` | 4-lane parallel integer 32-bit addition |
| `0x1` | `VSUB.VV vd, vs1, vs2` | `vd[i] = vs1[i] - vs2[i]` | 4-lane parallel integer 32-bit subtraction |
| `0x2` | `VMUL.VV vd, vs1, vs2` | `vd[i] = vs1[i] * vs2[i]` | 4-lane parallel integer 32-bit multiplication (low) |
| `0x3` | `VXOR.VV vd, vs1, vs2` | `vd[i] = vs1[i] ^ vs2[i]` | 4-lane parallel bitwise XOR |
| `0x4` | `VLOAD vd, (rs1)` | `vd = M[rs1 .. rs1+15]` | 128-bit vector memory load (4 × 32-bit burst) |
| `0x5` | `VSTORE vs2, (rs1)` | `M[rs1 .. rs1+15] = vs2` | 128-bit vector memory store (4 × 32-bit burst) |
| `0x6` | `VDOT rd, vs1, vs2` | `rd = Σ (vs1[i] * vs2[i])` | Signed 4-lane integer dot product reduction |
| `0x7` | `VMV.X.S rd, vs1` | `rd = vs1[0]` | Extract lane 0 scalar to general-purpose register |

The table is for `funct7` = 0. `funct7` = 1: `0x0` AND, `0x1` OR, `0x2` signed minimum, `0x3` signed maximum, `0x6` sum of the
elements of `vs1`. `funct7` = 2: `0x0` shift left, `0x1` logical and `0x2` arithmetic shift right, `0x3` unsigned minimum. All other
codes are illegal. The address of `VLOAD` and `VSTORE` must be a multiple of 4.

### Memory Map

| Address Range | Size | Target / Device | Access | Description |
| :--- | :---: | :--- | :---: | :--- |
| `0x0000_0000 – 0x0000_7FFF` | 32 KB | **IMEM** | R/X | Instruction memory, readable as data |
| `0x2000_0000` | 4 B | **tohost** | W | Test verdict, for simulation |
| `0x8000_0000 – 0x8000_7FFF` | 32 KB | **DRAM** | R/W | Data memory |

---

## Repository Layout

```
MIST-EP1/
├── rtl/
│   ├── mist_ep1_core.sv        multi-cycle RV32IMAC datapath & control FSM
│   ├── mist_ep1_soc.sv         minimal SoC wrapper (IMEM, DRAM, tohost)
│   ├── mist_ep1_valu.sv        4-lane SIMD ALU + dot-product reduction
│   └── mist_ep1_vregfile.sv    32 × 128-bit vector register file
├── shared/                     shared leaf cells (ALU, RegFile, CSR, MulDiv, RVC, ImmGen, Branch)
├── tb/                         testbenches
├── tests/                      regression test baseline (expected.txt)
├── programs/                   directed scalar & vector test generators
├── verif/                      architecture tests and comparison with Spike: set-up and results
├── fpga/arty_bench/            benchmark SoC for the Arty A7-100T, board logs and reports
└── sw/                         binary-to-hex utility
```

---

## License

Released under the [MIT License](LICENSE) — free for commercial, research, and academic use.
