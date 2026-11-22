# MIST-EP1 Core Benchmark Report

Cycle-accurate performance evaluation of the **MIST-EP1** (RV32IMAC + Vector/SIMD) core in Verilator simulation.

---

## Executive Summary

| Benchmark | Workload | Status | Cycles | Score |
| :--- | :--- | :---: | :---: | :---: |
| **CoreMark 1.0** | 10 iterations | **PASS** | 7,787,290 | **1.2841 CoreMark/MHz** |
| **Dhrystone 2.1** | 1,000 runs | **PASS** | 1,216,073 | **0.467 DMIPS/MHz** (CPI = 2.471) |

---

## Detailed Performance Analysis

### 1. CoreMark 1.0

- **Compiler:** `riscv64-unknown-elf-gcc (13.2.0) -march=rv32imac_zicsr -mabi=ilp32 -O2`
- **Total Ticks:** 7,787,290 cycles across 10 iterations (778,729.0 cycles/iteration)
- **Validation:** All 4 validation checksums verified (`seedcrc=0xe9f5`, `crclist=0xe714`, `crcmatrix=0x1fd7`, `crcstate=0x8e3a`, `crcfinal=0xfcaf`).
- **CoreMark / MHz:** **1.2841**

### 2. Dhrystone 2.1

- **Execution:** 1,000 runs, non-register variables.
- **Cycles:** 1,216,073 cycles for 492,031 instructions retired.
- **Cycles Per Instruction (CPI):** **2.471**
- **Dhrystones / Second / MHz:** **822**
- **DMIPS / MHz:** **0.467** (VAX-11/780 baseline of 1,757 Dhrystones/second).

---

## Reproduction Commands

```bash
# Build Verilator model and execute full benchmark suite
make bench

# Or run benchmarks individually
make coremark
make dhrystone
```
