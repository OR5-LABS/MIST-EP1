<div align="center">

# MIST-EP1

**A multi-cycle RV32IMAC core with a 128-bit integer vector unit, for linear algebra and signal processing on FPGAs**

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV32IMAC%20%2B%20vector%20subset-orange" alt="ISA"/>
  <img src="https://img.shields.io/badge/Pipeline-Multi--cycle-purple" alt="Pipeline"/>
  <img src="https://img.shields.io/badge/CoreMark%2FMHz-1.84-0969da" alt="CoreMark/MHz"/>
  <img src="https://img.shields.io/badge/DMIPS%2FMHz-0.75-0969da" alt="DMIPS/MHz"/>
  <img src="https://img.shields.io/badge/Artix--7-100%20MHz-0969da" alt="Artix-7 clock"/>
  <a href="https://github.com/OR5-LABS/MIST-EP1/actions/workflows/ci.yml"><img src="https://github.com/OR5-LABS/MIST-EP1/actions/workflows/ci.yml/badge.svg" alt="CI"/></a>
  <img src="https://img.shields.io/badge/License-MIT-green" alt="License"/>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5" alt="LinkedIn"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-brightgreen?logo=google-chrome" alt="or5.org"/></a>
</p>

</div>

![Block diagram of MIST-EP1: fetch, execute, memory, multiply and divide, vector unit with four lanes](diagram.svg)

## Overview

MIST-EP1 joins a small scalar core with a vector unit of four 32-bit lanes. The unit executes a subset of RVV 1.0 (32-bit elements, `VLEN` 128, `LMUL` 1 and 2) and a set of custom SIMD instructions. Vector arithmetic finishes in the background while the scalar core goes on.

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC_Zicsr_Zifencei`, counters `cycle` and `instret`, RVV 1.0 subset, custom SIMD instructions |
| **Microarchitecture** | Multi-cycle scalar core; one vector arithmetic instruction every 4 cycles |
| **Vector unit** | 4 lanes of 32 bits, one 32 × 32-bit multiplier per lane |
| **Vector registers** | 32 × 128 bits |
| **Privilege modes** | Machine (M) |
| **Interrupts** | Machine timer, software and external |
| **Memory interface** | Separate instruction and data ports for synchronous memories, with a wait input |
| **Debug** | Debug port for an external debug module: halt, resume, single step, register and CSR access |
| **Target FPGA** | Digilent Arty A7-100T |

## Features

- **RVV 1.0 subset:** strided and unit-stride memory access, add, subtract, multiply, multiply-accumulate, minimum, compare, merge, all with 32-bit elements
- **Masking and grouping:** masked operations and register groups of two for up to 8 elements
- **Custom SIMD:** 17 instructions, among them dot product, element sum, logic, shifts, minimum and maximum
- **Vector state:** `mstatus.VS` with Dirty tracking, for context switches
- **Precise traps:** vector instructions trap before they change registers or memory
- **Misaligned scalar loads and stores** complete in hardware
- **Plain SystemVerilog** without proprietary IP

## Performance

Measured on a Digilent Arty A7-100T, program and data in block RAM, GCC 14.2.0, `rv32im`, unmodified EEMBC CoreMark sources.

| Benchmark | 100 MHz | Per MHz |
| :--- | :---: | :---: |
| CoreMark | **184.2** | 1.842 |
| Dhrystone 2.1 | **75.2 DMIPS** | 0.752 |

Steps to repeat the runs: [fpga/arty_bench/](fpga/arty_bench/README.md).

## FPGA Implementation

The core in the benchmark SoC, placed and routed with AMD Vivado 2023.2 for the Artix-7 `xc7a100tcsg324-1`.

| | |
| :--- | :---: |
| Clock (timing met) | 100 MHz |
| LUTs | 5,183 |
| Registers | 2,336 |
| DSP blocks | 20 |
| Block RAM | 0 |

## Verification

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests (Sail reference) | **145 / 145** |
| Random programs with vector instructions and interrupts against Spike | 8,000,000 instructions, 0 differences |
| Custom SIMD operations against a reference | 1,020,000 results, 0 wrong |
| Upstream `riscv-tests` | 76 / 78 |
| Planted bugs | 16 / 16 found |

Full report: [tests.md](tests.md).

## Getting Started

### Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.020 or later | RTL simulation |
| **RISC-V GCC** | 13.2 or later (`riscv-none-elf-*` or `riscv64-unknown-elf-*`) | Test programs; with `zve32x` support |
| **Python** | 3.10 or later | Test programs |

Set `RISCV_TC=/path/to/toolchain/bin` if the RISC-V compiler is not on `PATH`.

### Build and test

```bash
./build.sh sim        # smoke programs: scalar core, custom SIMD, RVV subset
./build.sh rvfi       # check of the RVFI trace
./run_vector.sh       # RVV rules, traps, custom SIMD operations
./run_debug.sh        # debug port
./run_negative.sh     # negative controls
./run_tests.sh        # all test scripts against tests/expected.txt
```

## Vector Instructions

| Group | Instructions |
| :--- | :--- |
| Configuration | `vsetvli`, `vsetivli`, `vsetvl` with e32 and m1 or m2 |
| Memory | `vle32.v`, `vse32.v`, `vlse32.v`, `vsse32.v` |
| Add, subtract, minimum, compare | `vadd.vv/.vx`, `vsub.vv/.vx`, `vminu.vv`, `vmseq.vv` |
| Multiply | `vmul.vv/.vx`, `vmulhu.vv/.vx`, `vmacc.vv`, `vnmsac.vx` |
| Merge, move | `vmerge.vvm/.vxm`, `vmv.v.v`, `vmv.v.x`, `vmv.x.s` |
| Custom arithmetic (`0x0B`) | `VADD`, `VSUB`, `VMUL`, `VXOR`, AND, OR, signed and unsigned minimum, signed maximum, shifts |
| Custom memory and scalar results | `VLOAD`, `VSTORE`, `VDOT`, element sum, `VMV.X.S` |

All other vector codes raise an illegal-instruction exception. Software sets `mstatus.VS` before it uses the RVV instructions; vector
addresses are multiples of 4. Encodings, rules, cycles and memory map: [docs/design-notes.md](docs/design-notes.md).

## Repository Layout

```
MIST-EP1/
├── rtl/
│   ├── mist_ep1_core.sv        scalar core and vector unit, connected
│   ├── mist_ep1_vec.sv         vector unit: RVV subset and custom SIMD instructions
│   ├── mist_ep1_soc.sv         minimal SoC wrapper (IMEM, DRAM, tohost)
│   └── mist_ep1_vregfile.sv    32 × 128-bit vector register file
├── shared/                     the MIST-ES scalar core with atomics and an interface for the vector unit
├── tb/                         testbenches
├── tests/                      regression test baseline (expected.txt)
├── programs/                   directed scalar & vector test generators
├── verif/                      architecture tests and comparison with Spike
├── fpga/arty_bench/            benchmark SoC for the Arty A7-100T
└── sw/                         binary-to-hex utility
```

## Documentation

- [tests.md](tests.md): tests and results
- [docs/design-notes.md](docs/design-notes.md): microarchitecture, instruction sets, cycles, memory map
- [verif/README.md](verif/README.md): set-up of the reference models
- [fpga/arty_bench/README.md](fpga/arty_bench/README.md): benchmark design for the Arty A7-100T

## License

Released under the [MIT License](LICENSE).
