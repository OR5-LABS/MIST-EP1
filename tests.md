# Verification and test report: MIST-EP1

MIST-EP1 is a multi-cycle RV32IMAC core with Zicsr, Zifencei and Zicntr, machine mode only, with a subset of
the RVV 1.0 vector instructions and custom SIMD instructions. All results below belong to RTL commit `dfe4559`.
Simulator: Verilator 5.036.

## 1. Summary

| Method | Result |
| :--- | :--- |
| Random programs compared with Spike, vector instructions and interrupts included | 8,000,000 instructions, 0 differences |
| RISC-V architecture tests (`riscv-arch-test` `ff048d2`, Sail 0.17.1 reference), without the six `Sm_V` tests | **145 / 145** |
| Upstream `riscv-tests` (`d11abcf`) | 76 / 78 |
| Custom SIMD operations against a reference | 1,020,000 results, 0 wrong |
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
| 9 | Misaligned vector accesses trap with the address in `mtval` and change nothing |
| 10 | The custom instructions reach all 32 registers |
| 11 | Reserved scalar encodings, unknown CSRs and misaligned atomics trap |
| 12 | With `mstatus.VS` = 0 vector instructions and CSRs trap |
| 13 | Subtraction, unsigned minimum, high half of a product, multiply-subtract, and a scalar first operand |
| 14 | Strided loads and stores: forward, backward, stride 0, masked, `LMUL` = 2 |
| 15 | An instruction directly after one with `LMUL` = 2 uses its last result, also as a mask |
| 16 | An instruction that changes the vector state sets `mstatus.VS` to Dirty, and `SD` |

## 3. Comparison with Spike

Random programs run at the same time on the RTL and on Spike, the RISC-V reference simulator, configured as RV32IMAC with
Zve32x and `VLEN` = 128. After every instruction the bench compares the address, the register result, the memory writes, the trap
state, all 32 vector registers, `vl` and `vtype`. The programs use legal and illegal register groups, masks, short vectors, and
vector settings that neither supports.

| | |
| :--- | ---: |
| Instructions, half of them with wait states on both memory ports | 8,000,000 |
| Traps | 316,138 |
| Interrupts | 526,562 |
| `vsetvli`, `vsetivli`, `vsetvl` | 79,456 |
| Other vector instructions | 318,666 |
| of these masked / with `vl` = 0 / trapped | 49,723 / 23,308 / 156,849 |
| Interrupts taken while vector arithmetic finishes in the background | 3,041 |
| Differences | 0 |

The programs reset `mstatus.VS` to Initial from time to time, so that a missing Dirty state is seen.

Sixteen bugs were planted, one at a time, in copies of the RTL. All were found:

| Planted bug | Spike | `run_vector.sh` |
| :--- | :---: | :---: |
| Operands of a subtraction swapped | yes | yes |
| Unsigned minimum compares signed values | yes | yes |
| High half of an unsigned product computed from a signed value | yes | yes |
| Multiply-subtract adds | yes | yes |
| Scalar operand missing for the second register of a group | yes | yes |
| Odd first source register accepted at `LMUL` = 2 | yes | yes |
| Odd second source register accepted at `LMUL` = 2 | yes | yes |
| Second register of a group uses the mask of the first | yes | yes |
| Masked loads and stores access all elements | yes | yes |
| `LMUL` = 2 load writes both halves to the first register | yes | yes |
| An instruction that traps still writes its result | yes | yes |
| `mstatus.VS` never becomes Dirty | yes | yes |
| Vector instructions run with `mstatus.VS` = 0 | yes | yes |
| Wrong `mtval` for a misaligned vector access | no | yes |
| An interrupt cancels arithmetic in the background | yes | not run |
| A store does not wait for a busy memory | with wait states | no |

The checks for the mask of the second register, `mtval` and the Dirty state were added after this round had shown that they were missing.

## 4. RISC-V architecture tests

Every test compares its results with values computed by the Sail RISC-V model. The six
`Sm_V` tests are not counted: they are for the complete vector extension. One of them passes; the other five need a writable
`vstart` or element widths and `LMUL` values that the core does not have. The interrupt tests use the timer, software
and external interrupt inputs.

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

Digilent Arty A7-100T, 100 MHz, code and data in block RAM. Each run is timed by the cycle counter of the SoC and by the PC
that receives the report. Both programs are scalar.

| | CoreMark | Dhrystone 2.1 |
| :--- | :---: | :---: |
| Score | **184.2 CoreMark**, 1.842 per MHz | **75.1 DMIPS**, 0.751 per MHz |
| Iterations | 5,000 | 500,000 |
| Cycles | 2,713,867,761 | 378,500,039 |
| Time from the cycle counter | 27.14 s | 3.79 s |
| Time measured by the PC | 27.14 s | 3.79 s |
| Result check | Checksums correct | Correct |

AMD Vivado 2023.2, benchmark SoC after place and route: setup slack +0.448 ns, hold slack +0.086 ns. The core alone uses
5,183 LUTs (308 of them as memory), 2,336 registers and 20 DSP blocks. Logs and reports:
[fpga/arty_bench/results/](fpga/arty_bench/results/).

## 7. Reproducing the results

`./run_tests.sh` runs section 2; it needs Verilator and a RISC-V GCC with `zve32x`. Architecture tests and the
comparison with Spike: [verif/README.md](verif/README.md). Benchmarks: [fpga/arty_bench/](fpga/arty_bench/).
