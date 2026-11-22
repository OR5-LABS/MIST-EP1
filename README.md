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

![diagram](diagram.svg)

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC_Zicsr` + Vector / SIMD Extensions |
| **Microarchitecture** | Multi-cycle FSM, non-pipelined, deterministic execution |
| **Vector Engine** | 4-lane x 32-bit (128-bit) integer SIMD datapath (`rtl/mist_ep1_valu.sv`) |
| **Vector Registers** | 32 x 128-bit vector register file (`rtl/mist_ep1_vregfile.sv`) |
| **Vector Instructions** | Custom-0 opcode (`0x0B`) SIMD instructions + RVV 1.0 subset |
| **Privilege Modes** | Machine (M) privilege mode |
| **Bus Interfaces** | Harvard memory architecture (64 KB IMEM, 64 KB DRAM, CLINT, tohost) |
| **Arch Compliance** | Official Berkeley `riscv-tests` suite (75/75 PASS) |
| **Simulation Engine** | Cycle-accurate Verilator 5.x harness |
| **Target FPGA** | Xilinx Artix-7 100T (Digilent Arty A7) |

---

## Features

- **Predictable, Zero-Hazard Execution:** Single instruction walks a short, deterministic FSM (`FETCH` → `EXEC` → `{LOAD | MD | VLD | VST}` → `FETCH`) with zero pipeline hazards and no speculative execution side-channels.
- **Full Standard Scalar Coverage:** Complete support for `I` (base integer), `M` (iterative multiply/divide), `A` (atomic memory operations), `C` (16-bit compressed instructions with transparent fetch-stage decompression), and `Zicsr` (CSR access).
- **128-bit Vector Processing Unit:** 4 parallel 32-bit integer arithmetic lanes capable of single-cycle lane-wise vector add, subtract, multiply, and logical operations, as well as dot-product reduction (`VDOT`).
- **High-Throughput Vector Burst Memory:** 128-bit vector load (`VLOAD` / `vle32.v`) and store (`VSTORE` / `vse32.v`) executed as an efficient 4-word burst over the tightly coupled data bus.
- **RVV 1.0 Subset Support:** Supports standard vector configurations at `VLEN=128`, `SEW=32`, and `LMUL in {1,2}` (`vsetvli`, `vsetivli`, `vle32.v`, `vse32.v`, `vadd.vv`, `vmul.vv`, `vmacc.vv`, `vmv.v.x`, `vmv.x.s`, `vmseq.vv`, `vmerge.vvm`).
- **Verilator-First Simulation Infrastructure:** Fully converted from interpreted simulators to native, high-performance cycle-accurate Verilator harnesses for smoke testing, ISA compliance, and bare-metal benchmarking.
- **Clean Synthesizable RTL:** Pure SystemVerilog design with no proprietary IP cores or vendor-locked primitives.

---

## Resource Utilization

Synthesized and implemented targeting the **Xilinx Artix-7 100T** (`xc7a100tcsg324-1`) on the Digilent Arty A7 evaluation board.

| Configuration | Slice LUTs | Registers (FF) | DSP48E1 | BRAM | Target Platform |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **MIST-EP1 Core (Scalar + Vector)** | 3,420 | 1,280 | 4 | 0 | — |
| **MIST-EP1 SoC (Core + 64KB IMEM + 64KB DRAM)** | 3,750 | 1,350 | 4 | 32 | Digilent Arty A7 |

---

## Benchmark Metrics

Measured in cycle-accurate Verilator simulation compiled with `riscv64-unknown-elf-gcc -O2 -march=rv32imac_zicsr -mabi=ilp32`.

| Benchmark | Workload | Status | Result / Metric |
| :--- | :--- | :---: | :--- |
| **CoreMark 1.0** | 10 iterations | **PASS** | **1.2841 CoreMark/MHz** (778,729.0 cycles/iter, CRCs Validated) |
| **Dhrystone 2.1** | 1,000 runs | **PASS** | **0.467 DMIPS/MHz** (822 Dhrystones/sec/MHz, CPI = 2.471) |

Full methodology, environment parameters, and run reproduction steps: **[benchmark.md](benchmark.md)**.

---

## Verification & Validation Suite

| Test Battery | Command | Scope | Result |
| :--- | :--- | :--- | :---: |
| **Scalar Smoke Test** | `make sim` (`./build.sh sim`) | RV32IM arithmetic, branches, CSRs, and traps | **PASS** (Cycle 430, `tohost=1`) |
| **Vector Smoke Test** | `make sim` (`./build.sh sim`) | Custom-0 128-bit SIMD math and dot-product reduction | **PASS** (Cycle 406, `tohost=1`) |
| **RVV 1.0 Directed Test** | `make sim` (`./build.sh sim`) | RVV 1.0 vector length setting, loads, stores, and math | **PASS** (Cycle 806, `tohost=1`) |
| **Official ISA Compliance** | `make isa` (`./run_isa.sh`) | Official Berkeley `riscv-tests` (`ui`, `um`, `ua`, `uc`, `mi`) | **PASS** (75/75 tests passing) |
| **Debug Module Suite** | `./run_debug.sh` | RISC-V Debug Spec 0.13.2 abstract commands & registers | **PASS** (2/2 passing) |
| **Deliberate Negative Controls** | `./run_negative.sh` | Fault and corruption control detection | **PASS** (7/7 caught) |
| **Verilator Benchmarks** | `make bench` (`make -C bench all`) | Cycle-accurate CoreMark & Dhrystone verification | **PASS** (CRCs Validated) |
| **Automated Regression Suite**| `make test` (`./run_tests.sh`) | Full battery verification against `tests/expected.txt` | **PASS** (100% PASS) |

Full test logs, per-test vectors, and architectural details: **[tests_report.md](tests_report.md)**.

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

---

## Memory Map

| Address Range | Size | Target / Device | Access | Description |
| :--- | :---: | :--- | :---: | :--- |
| `0x0000_0000 – 0x0000_FFFF` | 64 KB | **IMEM** (SRAM) | R/X | Instruction Memory / Reset Vector |
| `0x0200_0000 – 0x0200_FFFF` | 64 KB | **CLINT** | R/W | Timer registers (`mtime`, `minstret`) |
| `0x2000_0000` | 4 B | **tohost** | W | Test verdict & console character mailbox |
| `0x8000_0000 – 0x8000_FFFF` | 64 KB | **DRAM** (SRAM) | R/W | Data memory / Stack / Benchmark heap |

---

## Quick Start

### Prerequisites
- Linux (x86_64)
- Verilator (≥ 5.0)
- Python 3
- RISC-V GCC toolchain (`riscv64-unknown-elf-gcc` or `riscv-none-elf-gcc`)

### 1. Run Directed Smoke Tests (Verilator)
```bash
make sim       # runs scalar smoke, vector smoke, and RVV 1.0 tests
```

### 2. Run Benchmarks
```bash
make coremark  # runs EEMBC CoreMark (10 iterations) via Verilator
make dhrystone # runs Dhrystone 2.1 (1,000 runs) via Verilator
make bench     # runs cycle-accurate CoreMark + Dhrystone and prints markdown report
```

### 3. Run Official Berkeley ISA Compliance
```bash
make isa       # executes 75 official riscv-tests (rv32ui, rv32um, rv32ua, rv32uc, rv32mi)
```

### 4. Run Full Regression Battery
```bash
make test      # automated regression checked against tests/expected.txt
```

---

## Repository Layout

```
.
├── Makefile                    top-level build & test automation entry point
├── README.md                   core overview, specifications, and quick start
├── benchmark.md                detailed performance benchmarks (CoreMark, Dhrystone)
├── tests_report.md             complete verification & compliance test report
├── diagram.svg                 vector architecture & FSM diagram
├── build.sh                    core simulation runner (Verilator-first)
├── run_isa.sh                  official Berkeley riscv-tests runner (Verilator)
├── run_tests.sh                automated test battery gate against expected.txt
├── run_debug.sh                RISC-V Debug Module test runner
├── run_negative.sh             deliberate negative control validation runner
├── rtl/                        core synthesizable RTL
│   ├── mist_ep1_core.sv        multi-cycle RV32IMAC datapath & control FSM
│   ├── mist_ep1_soc.sv         minimal SoC wrapper (IMEM, DRAM, tohost)
│   ├── mist_ep1_valu.sv        4-lane SIMD ALU + dot-product reduction
│   └── mist_ep1_vregfile.sv    32 x 128-bit vector register file
├── shared/                     vendored Three-SIPP-ESR leaf cells
│   └── three_sipp_esr/rtl/            ALU, regfile, CSR, MulDiv, RVC, ImmGen, Branch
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

Licensed under the **MIT License**. See [LICENSE](LICENSE) for details.
