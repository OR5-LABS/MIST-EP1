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
| **ISA** | `RV32IMAC_Zicsr` + Vector / SIMD Extensions |
| **Microarchitecture** | Multi-cycle FSM, non-pipelined, deterministic |
| **Vector Engine** | 4-lane × 32-bit (128-bit) integer SIMD datapath |
| **Vector Registers** | 32 × 128-bit vector register file |
| **Vector Instructions** | Custom-0 opcode (`0x0B`) SIMD instructions + RVV 1.0 subset |
| **Privilege Modes** | Machine (M) |
| **Bus Interfaces** | Harvard memory architecture (64 KB IMEM, 64 KB DRAM, CLINT, tohost) |
| **Debug** | RISC-V External Debug via JTAG (debug spec 0.13.2, DTM + DM) |
| **Target FPGA** | Digilent Arty A7-100T |

---

## Features

- **RVV 1.0 subset:** `VLEN=128`, `SEW=32`, `LMUL ∈ {1,2}` with `vsetvli`, `vsetivli`, `vle32.v`, `vse32.v`, `vadd.vv`, `vmul.vv`, `vmacc.vv`, `vmv.v.x`, `vmv.x.s`, `vmseq.vv`, `vmerge.vvm`
- **Misaligned loads and stores** complete in hardware as two memory accesses, without a trap
- **Debugger functions:** halt, register and CSR inspection, single-step
- **Plain SystemVerilog** without proprietary IP

---

## Resource Utilization

Synthesized and implemented using **AMD Vivado** for the `xc7a100tcsg324-1`.

| Configuration | LUTs | BRAM | DSP |
| :--- | :---: | :---: | :---: |
| **MIST-EP1 Core** (OOC) | 10,931 | 0 | 48 |

---

## Benchmark Metrics

Measured on FPGA **Arty A7-100T**.

| Benchmark | At 25 MHz |
| :--- | :--- |
| **CoreMark 1.0** (10 iter) | **1.31 CoreMark/MHz** |
| **Dhrystone 2.1** (1,000 runs) | **0.451 DMIPS/MHz** |

Detailed results: **[tests.md](tests.md)**

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.018 or later | Cycle-accurate RTL simulation |
| **Icarus Verilog** | 12.0 or later | Core simulation (`iverilog` / `vvp`) |
| **Python** | 3.10 or later | Test-program builders and co-simulation |
| **RISC-V GCC** | 13.0 or later (`riscv-none-elf-*` or `riscv64-unknown-elf-*`) | Compiling firmware and test programs |
| **Vivado** | 2023.2 *(optional)* | FPGA builds |

Set `RISCV_TC=/path/to/toolchain/bin` to point at a non-`PATH` toolchain.

---

## Build & Test

```bash
./build.sh sim        # scalar smoke, vector smoke, and RVV 1.0 tests
./build.sh rvfi       # RVFI self-check (use 'neg' for negative control)
./build.sh cosim      # co-simulate scalar instructions against golden ISA model
./build.sh clean      # remove build and simulation artifacts
./run_debug.sh        # RISC-V Debug Module abstract commands verification
./run_negative.sh     # deliberate fault and corruption control detection
./run_tests.sh        # full regression battery checked against tests/expected.txt
```

`make` runs the smoke test; `make help` lists the shortcuts for the other scripts.

---

## Vector Instruction Set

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
├── rtl/
│   ├── mist_ep1_core.sv        multi-cycle RV32IMAC datapath & control FSM
│   ├── mist_ep1_soc.sv         minimal SoC wrapper (IMEM, DRAM, CLINT, tohost)
│   ├── mist_ep1_valu.sv        4-lane SIMD ALU + dot-product reduction
│   └── mist_ep1_vregfile.sv    32 × 128-bit vector register file
├── shared/                     shared leaf cells (ALU, RegFile, CSR, MulDiv, RVC, ImmGen, Branch)
├── tb/                         testbenches
├── tests/                      regression test baseline (expected.txt)
├── programs/                   directed scalar & vector test generators
└── sw/                         firmware, binary-to-hex utilities, linker script
```

---

## License

Released under the [MIT License](LICENSE) — free for commercial, research, and academic use.
