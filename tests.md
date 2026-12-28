# Verification and test report: MIST-EP1

MIST-EP1 is a multi-cycle RV32IMAC core with Zicsr, Zifencei and Zicntr, machine mode only, with a subset of
the RVV 1.0 vector instructions and custom SIMD instructions. All results below belong to RTL commit `e31a9f1`,
except the FPGA results, which belong to `a77b0ab` and do not include the ten vector instructions added since.
Simulators: Verilator 5.036 and Icarus Verilog 12.

## 1. Summary

| Method | Result |
| :--- | :--- |
| Random programs compared with Spike, vector instructions included | 4,000,000 instructions, 0 differences |
| RISC-V architecture tests (`riscv-arch-test` `ff048d2`, Sail 0.17.1 reference), without the six `Sm_V` tests | **145 / 145** |
| Upstream `riscv-tests` (`d11abcf`) | 76 / 78 |
| Custom SIMD operations against a reference | 2,040,000 results, 0 wrong |
| Repository regression (`run_tests.sh`) | 4 / 4 scripts |

## 2. Repository regression

`run_tests.sh` compares the exit code and the number of PASS and FAIL lines of every script with
`tests/expected.txt`. FAIL lines come from negative controls, which must fail.

| Script | What it checks | PASS lines | FAIL lines |
| :--- | :--- | :---: | :---: |
| `build.sh` | Smoke programs for the scalar unit, the custom SIMD instructions and the RVV subset | 3 | 0 |
| `run_vector.sh` | The rules in the table below; every custom SIMD operation with random and extreme operands | 2 | 0 |
| `run_debug.sh` | Halt, resume, register and CSR access, with a negative control | 2 | 0 |
| `run_negative.sh` | Damaged programs and values are detected | 0 | 7 |

`programs/rvv_rules.S`. The checks that apply to a complete vector unit were also run on Spike and pass there.

| Check | Rule |
| :---: | :--- |
| 0 | `vl` follows the requested length, `VLMAX` for `rs1` = `x0`, and is kept for `rs1` = `rd` = `x0` |
| 1, 2 | `vl`, `vtype` and `vlenb` can be read, `vcsr`, `vxrm` and `vxsat` also written; a setting that is not supported sets `vill`, and vector instructions then trap |
| 3, 4 | Tail and masked-off elements keep their value, also for `vl` = 0 and `LMUL` = 2; odd register numbers trap at `LMUL` = 2 |
| 5 | `vmseq.vv` changes the bits of active elements only |
| 6 | Masked loads and stores change active elements only |
| 7 | Merges and moves |
| 8 | Vector and custom instructions that do not exist trap |
| 9 | Misaligned vector accesses trap and change nothing |
| 10 | The custom instructions reach all 32 registers |
| 11 | Reserved scalar encodings, unknown CSRs and misaligned atomics trap |
| 12 | With `mstatus.VS` = 0 vector instructions and CSRs trap |
| 13 | Subtraction, unsigned minimum, high half of a product, multiply-subtract, and a scalar first operand |
| 14 | Strided loads and stores: forward, backward, stride 0, masked, `LMUL` = 2 |

## 3. Comparison with Spike

Random programs run at the same time on the RTL and on Spike, the RISC-V reference simulator, configured as RV32IMAC with
Zve32x and `VLEN` = 128. After every instruction the bench compares the address, the register result, the memory writes, the trap
state, all 32 vector registers, `vl` and `vtype`. The programs use legal and illegal register groups, masks, short vectors, and
vector settings that neither supports.

| | |
| :--- | ---: |
| Instructions | 4,000,000 |
| Traps | 197,575 |
| `vsetvli`, `vsetivli`, `vsetvl` | 52,339 |
| Other vector instructions | 201,363 |
| of these masked / with `vl` = 0 / trapped | 31,504 / 17,179 / 95,814 |
| Differences | 0 |

Nine bugs planted in copies of the vector unit at `a77b0ab`, and fifteen in the instructions added since, were all found.

## 4. RISC-V architecture tests

Every test compares its results with values computed by the Sail RISC-V model. The six
`Sm_V` tests are left out: they need a writable `vstart` and the element widths and `LMUL` values of the complete vector
extension. The core has no interrupt inputs; the interrupt tests check that nothing is ever pending or enabled.

| Group | Passed |
| :--- | :---: |
| I | 39 / 39 |
| M, Zmmul | 12 / 12 |
| Zaamo, Zalrsc | 11 / 11 |
| Zca | 26 / 26 |
| Zicsr, Zicntr, Zifencei | 9 / 9 |
| Exceptions | 7 / 7 |
| Interrupts | 12 / 12 |
| Machine-mode CSRs and trap return (Sm) | 29 / 29 |
| **Total** | **145 / 145** |

## 5. Upstream riscv-tests

`rv32ui`, `rv32um`, `rv32ua`, `rv32uc` and `rv32mi`: 76 / 78 pass.

| Test | Reason |
| :--- | :--- |
| `rv32mi/breakpoint` | Tests trigger registers, which this core does not have |
| `rv32mi/pmpaddr` | Tests physical memory protection, which this core does not have |

## 6. Benchmarks and FPGA implementation

Digilent Arty A7-100T, 40 MHz, code and data in block RAM. Each run is timed by the cycle counter of the SoC and by the PC
that receives the report. Both programs are scalar.

| | CoreMark | Dhrystone 2.1 |
| :--- | :---: | :---: |
| Score | **1.842 CoreMark/MHz** | **0.752 DMIPS/MHz** |
| Iterations | 2,000 | 500,000 |
| Cycles | 1,085,547,423 | 378,000,039 |
| Time from the cycle counter | 27.14 s | 9.45 s |
| Time measured by the PC | 27.14 s | 9.46 s |
| Result check | Checksums correct | Correct |

AMD Vivado 2023.2, benchmark SoC after place and route: setup slack +0.707 ns, hold slack +0.131 ns. The core alone uses
10,463 LUTs (44 of them as memory), 4,943 registers and 48 DSP blocks. Logs and reports:
[fpga/arty_bench/results/](fpga/arty_bench/results/).

## 7. Reproducing the results

`./run_tests.sh` runs section 2; it needs Verilator, Icarus Verilog and a RISC-V GCC with `zve32x`. Architecture tests and the
comparison with Spike: [verif/README.md](verif/README.md). Benchmarks: [fpga/arty_bench/](fpga/arty_bench/).
