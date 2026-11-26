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

A compact, fully verified **RV32IMAC** vector and packed-SIMD processor core in synthesizable SystemVerilog. Built around a deterministic multi-cycle state machine with zero pipeline or hazard overhead, MIST-EP1 integrates a 4-lane (4 × int32) 128-bit SIMD execution engine, a 32 × 128-bit vector register file, custom-0 packed-SIMD vector instructions, and an RVV 1.0 subset to accelerate linear algebra, signal processing, and data-parallel workloads on FPGA soft-cores and embedded edge systems.

<!-- Architectural diagram on hold per project roadmap -->

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC_Zicsr` + Vector / SIMD Extensions |
| **Microarchitecture** | Multi-cycle FSM, non-pipelined, deterministic execution |
| **Vector Engine** | 4-lane × 32-bit (128-bit) integer SIMD datapath (`rtl/mist_ep1_valu.sv`) |
| **Vector Registers** | 32 × 128-bit vector register file (`rtl/mist_ep1_vregfile.sv`) |
| **Vector Instructions** | Custom-0 opcode (`0x0B`) SIMD instructions + RVV 1.0 subset |
| **Privilege Modes** | Machine (M) privilege mode |
| **Bus Interfaces** | Harvard memory architecture (64 KB IMEM, 64 KB DRAM, CLINT, tohost) |
| **Debug** | RISC-V External Debug via JTAG (debug spec 0.13.2, DTM + DM) |
| **Arch Compliance** | Official Berkeley `riscv-tests` suite (75/75 PASS) |
| **Simulation Engine** | Cycle-accurate Verilator 5.x harness |
| **Target FPGA** | AMD Xilinx Artix-7 100T (Digilent Arty A7) |

---

## Features

- **Predictable, Zero-Hazard Execution:** Single instruction walks a short, deterministic FSM (`FETCH` → `EXEC` → `{LOAD | MD | VLD | VST}` → `FETCH`) with zero pipeline hazards and no speculative execution side-channels.
- **Full Standard Scalar Coverage:** Complete support for `I` (base integer), `M` (iterative multiply/divide), `A` (atomic memory operations), `C` (16-bit compressed instructions with transparent fetch-stage decompression), and `Zicsr` (CSR access).
- **128-bit Vector Processing Unit:** 4 parallel 32-bit integer arithmetic lanes capable of single-cycle lane-wise vector add, subtract, multiply, and logical operations, as well as dot-product reduction (`VDOT`).
- **High-Throughput Vector Burst Memory:** 128-bit vector load (`VLOAD` / `vle32.v`) and store (`VSTORE` / `vse32.v`) executed as an efficient 4-word burst over the tightly coupled data bus.
- **RVV 1.0 Subset Support:** Supports standard vector configurations at `VLEN=128`, `SEW=32`, and `LMUL in {1,2}` (`vsetvli`, `vsetivli`, `vle32.v`, `vse32.v`, `vadd.vv`, `vmul.vv`, `vmacc.vv`, `vmv.v.x`, `vmv.x.s`, `vmseq.vv`, `vmerge.vvm`).
- **Hardware-Resolved Misalignment:** Unaligned loads and stores handled natively in hardware as two memory beats without raising exceptions.
- **RISC-V External Debug over JTAG:** JTAG Debug Transport Module (DTM) and RISC-V Debug Module (0.13.2 spec) supporting halt, register/CSR inspection, and single-step.
- **Clean Synthesizable RTL:** Pure SystemVerilog design with no proprietary IP cores or vendor-locked primitives.

---

## Resource Utilization

Synthesized and implemented with **AMD Vivado** targeting the **Digilent Arty A7-100T** FPGA (`xc7a100tcsg324-1`).

| Component / Target | Slice LUTs | Logic LUTs | Memory LUTs | Registers (FF) | DSP48E1 | Block RAM | LUT Utilization |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **MIST-EP1 Core (OOC)** | **10,931** | 10,883 | 48 | **5,287** | **48** | **0** | **17.2%** |

## Benchmark Metrics

Measured in cycle-accurate Verilator simulation and bare-metal execution on physical FPGA silicon targeting the **Digilent Arty A7-100T** (`xc7a100tcsg324-1`).

| Benchmark | Simulation (Verilator) | FPGA (Arty A7-100T @ 50 MHz) |
| :--- | :--- | :--- |
| **CoreMark 1.0** (10 iterations) | **1.2841 CoreMark/MHz** (~1.28) (778,729.0 cycles/iter, CRC Validated) | **1.31 CoreMark/MHz** (65.57 CoreMark, 762,519.8 cycles/iter, CRC Validated) |
| **Dhrystone 2.1** (1,000 runs) | **0.467 DMIPS/MHz** (CPI = 2.471, 822 Dhrystones/sec/MHz) | **0.447 DMIPS/MHz** (22.35 DMIPS, 786 Dhrystones/sec/MHz) |

```bash
# Run CoreMark simulation
cd coremark && ./run_coremark_10.sh

# Run Dhrystone simulation
cd dhrystone && ./run_dhrystone.sh

# Build & run benchmarks on physical Arty A7-100T FPGA
cd coremark && ./run_coremark_arty.sh
cd dhrystone && ./run_dhrystone_arty.sh
```

Detailed results, compiler flags, and methodology: **[benchmark.md](benchmark.md)**

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.018 or later | Cycle-accurate RTL simulation for benchmarks & verification |
| **Icarus Verilog** | 12.0 or later | Core simulation (`iverilog` / `vvp`) |
| **Python** | 3.10 or later | Test-program builders, co-simulation, report generation |
| **RISC-V GCC** | 13.0 or later (`riscv-none-elf-*` or `riscv64-unknown-elf-*`) | Compiling firmware, test suites, and benchmarks |
| **Vivado** | 2023.2 *(optional)* | FPGA synthesis and implementation for Arty A7 |

Set `RISCV_TC=/path/to/toolchain/bin` to point at a non-`PATH` toolchain.

---

## Build & Test

A top-level **Makefile** covers standard workflows. For fine-grained simulation control, every action is also accessible via `build.sh`.

### Makefile targets

```bash
make              # compile RTL + run scalar, vector, and RVV 1.0 smoke tests
make sim          # run all smoke suites via cycle-accurate Verilator
make coremark     # run CoreMark 1.0 benchmark (10 iterations via Verilator)
make dhrystone    # run Dhrystone 2.1 benchmark (1,000 runs via Verilator)
make bench        # run complete benchmark suite (CoreMark + Dhrystone)
make isa          # run official Berkeley riscv-tests ISA suites (RV32IMAC)
make test         # full regression check against tests/expected.txt
make clean        # remove simulation and build artifacts
make help         # list all targets
```

### All `build.sh` actions

```bash
./build.sh sim            # run scalar smoke, vector smoke, and RVV 1.0 tests
./build.sh coremark       # run CoreMark 1.0 benchmark (10 iterations)
./build.sh dhrystone      # run Dhrystone 2.1 benchmark (1,000 runs)
./build.sh bench          # run full Verilator benchmark suite
./build.sh isa            # run official Berkeley riscv-tests ISA suite
./build.sh rvfi           # run RVFI self-check (use 'neg' for negative control)
./build.sh cosim          # co-simulate scalar instructions against golden ISA model
./build.sh clean          # remove build and simulation artifacts
./run_debug.sh            # RISC-V Debug Module abstract commands verification
./run_negative.sh         # deliberate fault and corruption control detection
./run_tests.sh            # automated test battery gate against tests/expected.txt
```

### What each test covers

| Test | Target | What it covers |
| :--- | :--- | :--- |
| `Scalar Smoke` | `make sim` | Hand-assembled RV32IM arithmetic, branches, CSRs, traps, and tohost mailbox |
| `Vector Smoke` | `make sim` | Custom-0 128-bit SIMD lane math and dot-product reduction |
| `RVV 1.0 Directed` | `make sim` | RVV 1.0 vector length setting (`vsetvli`), unit-stride loads, stores, and arithmetic |
| `Debug Module` | `./run_debug.sh` | RISC-V Debug Spec 0.13.2 abstract commands, GPR access, and halt/resume |
| `Negative Controls` | `./run_negative.sh` | Injected vector corruption and DM negative test cases |
| `ISA Compliance` | `make isa` | Berkeley `riscv-tests` (`ui`, `um`, `ua`, `uc`, `mi`) across 75 test suites |
| `Regression Gate` | `make test` | Automated regression battery checked against `tests/expected.txt` |

Full pass/fail results, logs, and per-test details: **[tests_report.md](tests_report.md)**.

---

## RISC-V Architectural Compliance

MIST-EP1 is verified against the official **Berkeley ISA compliance suite** (`riscv-tests`), running through high-performance Verilator simulation.

### Official Berkeley ISA Tests (`riscv-tests`)

```bash
./run_isa.sh                        # run all 75 compliance tests via Verilator
```

| Suite | Scope / Instructions | Tests Passing / Total |
| :--- | :--- | :---: |
| `rv32ui` | Base Integer (ADDI, LUI, branches, loads, stores, shifts) | 39 / 39 *(1 skipped: `fence_i`)* |
| `rv32um` | Multiply & Divide (MUL, MULH, MULHSU, MULHU, DIV, DIVU, REM, REMU) | 8 / 8 |
| `rv32ua` | Atomics (`amoadd`, `amoand`, `amomax`, `amomin`, `amoor`, `amoswap`, `lrsc`) | 8 / 8 |
| `rv32uc` | 16-bit Compressed Instructions (`rvc`) | 1 / 1 |
| `rv32mi` | Machine-Mode Privilege & Traps (CSR, mret, ecall, illegal instruction) | 13 / 13 *(1 skipped: `pmpaddr`)* |
| **Total** | | **75 / 75 (100% Passing)** |

---

## Vector Instruction Set Summary

### Custom-0 Packed-SIMD Instructions (`opcode = 0x0B`)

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

### Memory Map

| Address Range | Size | Target / Device | Access | Description |
| :--- | :---: | :--- | :---: | :--- |
| `0x0000_0000 – 0x0000_FFFF` | 64 KB | **IMEM** (SRAM) | R/X | Instruction Memory / Reset Vector |
| `0x0200_0000 – 0x0200_FFFF` | 64 KB | **CLINT** | R/W | Timer registers (`mtime`, `minstret`) |
| `0x2000_0000` | 4 B | **tohost** | W | Test verdict & console mailbox |
| `0x8000_0000 – 0x8000_FFFF` | 64 KB | **DRAM** (SRAM) | R/W | Data memory / Stack / Benchmark heap |

---

## Repository Layout

```
MIST-EP1/
├── Makefile                    top-level build & test automation entry point
├── README.md                   core overview, specifications, and documentation
├── benchmark.md                detailed performance benchmarks (CoreMark, Dhrystone)
├── tests_report.md             complete verification & compliance test report
├── build.sh                    core simulation runner (Verilator-first)
├── run_isa.sh                  official Berkeley riscv-tests runner (Verilator)
├── run_tests.sh                automated test battery gate against expected.txt
├── run_debug.sh                RISC-V Debug Module test runner
├── run_negative.sh             deliberate negative control validation runner
├── rtl/                        core synthesizable SystemVerilog RTL
│   ├── mist_ep1_core.sv        multi-cycle RV32IMAC datapath & control FSM
│   ├── mist_ep1_soc.sv         minimal SoC wrapper (IMEM, DRAM, tohost)
│   ├── mist_ep1_valu.sv        4-lane SIMD ALU + dot-product reduction
│   └── mist_ep1_vregfile.sv    32 x 128-bit vector register file
├── shared/                     vendored leaf cells
│   └── three_sipp_esr/rtl/     ALU, regfile, CSR, MulDiv, RVC, ImmGen, Branch
├── bench/                      cycle-accurate Verilator benchmark suite & reporting
│   ├── Makefile                benchmark compilation & execution harness
│   ├── run_bench.py            automated benchmark report generator
│   ├── common/                 crt0.S, bench.ld, syscalls.c, printf.c, mist_ep1_io.h
│   ├── coremark/               CoreMark port & upstream sources
│   ├── verilator/              bench_top.sv, main.cpp, mist_ep1.vlt
│   └── results/                generated benchmark logs and report.md
├── coremark/                   bare-metal CoreMark runner scripts & documentation
├── dhrystone/                  Dhrystone 2.1 benchmark sources and runner
├── programs/                   directed scalar & vector test generators
├── tb/                         SystemVerilog testbenches
├── tests/                      regression baselines (expected.txt)
└── third_party/compliance/     official Berkeley riscv-tests source tree
```

---

## License

Released under the [MIT License](LICENSE) — free for commercial, research, and academic use.
