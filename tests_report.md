# MIST-EP1 Verification & Test Report

Comprehensive report of directed smoke tests, official Berkeley `riscv-tests` architectural compliance, and negative controls on the **MIST-EP1** (RV32IMAC + Vector/SIMD) processor core.

---

## 1. Test Summary Matrix

| Test Category | Command | Target / Suite | Verdict | Passing / Total |
| :--- | :--- | :--- | :---: | :---: |
| **Scalar Smoke** | `make sim` (`./build.sh sim`) | Three-SIPP-ESR RV32IM hand-assembled directed smoke | **PASS** | 1/1 |
| **Vector Smoke** | `make sim` (`./build.sh sim`) | Legacy packed-SIMD custom-0 vector smoke | **PASS** | 1/1 |
| **RVV 1.0 Subset** | `make sim` (`./build.sh sim`) | RVV 1.0 subset (VLEN=128, SEW=32) directed test | **PASS** | 1/1 |
| **Debug Module** | `./run_debug.sh` | RISC-V 0.13.2 Debug Module abstract commands | **PASS** | 2/2 |
| **ISA Compliance** | `make isa` (`./run_isa.sh`) | Berkeley `riscv-tests` (`ui`, `um`, `ua`, `uc`, `mi`) | **PASS** | 75/75 |
| **Negative Controls** | `./run_negative.sh` | Deliberately corrupted vectors & DM checks | **PASS** | 7/7 caught |
| **Full Regression** | `make test` (`./run_tests.sh`) | Automated regression against `tests/expected.txt` | **PASS** | 4/4 suites |

---

## 2. Berkeley ISA Compliance Breakdown (75/75 PASS)

- **`rv32ui` (Base Integer):** 39/39 passing (1 skipped: `fence_i` due to separate IMEM/DRAM Harvard architecture).
- **`rv32um` (Multiply / Divide):** 8/8 passing.
- **`rv32ua` (Atomics):** 8/8 passing (`amoadd_w`, `amoand_w`, `amomax_w`, `amomaxu_w`, `amomin_w`, `amominu_w`, `amoor_w`, `amoswap_w`, `amoxor_w`, `lrsc`).
- **`rv32uc` (Compressed 16-bit):** 1/1 passing (`rvc`).
- **`rv32mi` (Machine-Mode Privileged):** 13/13 passing (1 skipped: `pmpaddr` as PMP_REGIONS=0 in this configuration).

All compliance tests execute via cycle-accurate Verilator simulation.
