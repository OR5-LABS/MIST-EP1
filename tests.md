# Test report: MIST-EP1

MIST-EP1 is a multi-cycle RV32IMAC core with a vector unit: a subset of RVV 1.0 and custom SIMD instructions.

| | |
| :--- | :--- |
| Tested RTL | commit `dfe4559` |
| Simulator | Verilator 5.036 |
| Compiler | xPack GCC 14.2.0; GCC 15 for the architecture tests |
| Reference models | Spike `7d673bd`, Sail RISC-V model 0.17.1 |
| FPGA tool and board | AMD Vivado 2023.2, Digilent Arty A7-100T |

## 1. Summary

| Test | What it checks | Amount | Result | Section |
| :--- | :--- | :--- | :--- | :---: |
| Repository regression | All test scripts of the repository | 4 scripts | 4 / 4 | 2 |
| Directed tests | RVV rules, custom SIMD, debug port | 17 rule checks, 3 smoke programs | pass | 3 |
| Architecture tests | Instructions, CSRs, traps, interrupts | 145 programs | 145 / 145 | 4 |
| Random programs against Spike | Whole core state after every instruction | 8,000,000 instructions | 0 differences | 5 |
| Upstream `riscv-tests` | RV32IMAC and machine mode | 78 programs | 76 / 78 | 6 |
| Custom SIMD unit test | Every custom operation against a reference | 1,020,000 results | 0 wrong | 7 |
| NTT on the board | Scalar and vector code, results checked | 7 sizes, 64 to 4096 | all correct | 8 |
| All instruction codes | Decoder against the specification | 2^30 32-bit codes, every 16-bit code | 0 errors | 9 |
| Planted bugs | Quality of the test benches | 16 bugs | 16 found | 10 |
| CoreMark, Dhrystone on the board | Scores at 100 MHz | 27.1 s, 3.8 s | validated | 11 |

## 2. Repository regression

`run_tests.sh` compares the exit code and the number of PASS and FAIL lines of every script with
`tests/expected.txt`. FAIL lines come from negative controls, which must fail.

| Script | What it checks | PASS lines | FAIL lines | Result |
| :--- | :--- | :---: | :---: | :---: |
| `build.sh` | Smoke programs for the scalar core, the custom SIMD instructions and the RVV subset | 3 | 0 | pass |
| `run_vector.sh` | RVV rules; every custom SIMD operation with random and extreme operands | 2 | 0 | pass |
| `run_debug.sh` | Debug port, with a negative control | 2 | 0 | pass |
| `run_negative.sh` | Negative controls of the debug port test and of the RVFI check | 0 | 7 | pass |

## 3. Directed tests

| Program or bench | What it covers |
| :--- | :--- |
| `programs/build_smoke.py` | Scalar ALU, multiply and divide, branches, byte, halfword and word accesses, CSR access, ECALL and MRET |
| `programs/build_vsmoke.py` | `VLOAD`, `VSTORE`, `VADD`, `VSUB`, `VMUL`, `VXOR`, `VDOT`, `VMV.X.S` |
| `programs/build_rvv.py` | `vsetvli`, `vsetivli`, `vle32.v`, `vse32.v`, `vadd.vv`, `vmul.vv`, `vmacc.vv`, moves, `vl` = 3 with an undisturbed tail |
| `programs/rvv_rules.S` | The rules in the table below |
| `tb/tb_mist_ep1_valu.sv` | Custom SIMD operations, section 7 |
| `tb/tb_mist_ep1_debug.sv` | Halt, read and write of registers and debug CSRs, resume, EBREAK into debug mode |
| `tb/tb_mist_ep1_rvfi.sv` | RVFI trace: order numbers, PC chain, `x0`, instruction word, store data |

`programs/rvv_rules.S`: the checks that apply to a complete vector unit also run on Spike and pass there.

| Check | Rule |
| :---: | :--- |
| 0 | `vl` follows the requested length, `VLMAX` for `rs1` = `x0`, and is kept for `rs1` = `rd` = `x0` |
| 1, 2 | `vl`, `vtype` and `vlenb` can be read, `vcsr`, `vxrm` and `vxsat` also written; any other setting sets `vill`, and vector instructions then trap |
| 3, 4 | Tail and masked-off elements keep their value, also for `vl` = 0 and `LMUL` = 2; odd register numbers trap at `LMUL` = 2 |
| 5 | `vmseq.vv` changes the bits of active elements only |
| 6 | Masked loads and stores change active elements only |
| 7 | Merges and moves |
| 8 | Undefined vector and custom instructions trap |
| 9 | Misaligned vector accesses trap with the address in `mtval` and change nothing |
| 10 | The custom instructions reach all 32 registers |
| 11 | Reserved scalar encodings, unknown CSRs and misaligned atomics trap |
| 12 | With `mstatus.VS` = 0 vector instructions and CSRs trap |
| 13 | Subtraction, unsigned minimum, high half of a product, multiply-subtract, and a scalar first operand |
| 14 | Strided loads and stores: forward, backward, stride 0, masked, `LMUL` = 2 |
| 15 | An instruction directly after one with `LMUL` = 2 uses its last result, also as a mask |
| 16 | An instruction that changes the vector state sets `mstatus.VS` to Dirty, and `SD` |

## 4. RISC-V architecture tests

Suite: `riscv-arch-test` `ff048d2`. Every test compares its results with values computed by the Sail RISC-V model 0.17.1. Compiler: GCC 15.
Bench: the core with a 16 MB RAM and test devices for the timer, software and external interrupts.

| Group | Passed |
| :--- | :---: |
| I | 39 / 39 |
| M | 8 / 8 |
| Zmmul | 4 / 4 |
| Zaamo | 9 / 9 |
| Zalrsc | 2 / 2 |
| Zca | 26 / 26 |
| Zicsr | 6 / 6 |
| Zicntr | 2 / 2 |
| Zifencei | 1 / 1 |
| Exceptions | 7 / 7 |
| Interrupts | 12 / 12 |
| Machine-mode CSRs and trap return (Sm) | 29 / 29 |
| **Total** | **145 / 145** |

The six `Sm_V` programs are for cores with the complete vector extension and are counted separately: 1 of 6 passes; the others use a
writable `vstart` or other element widths and `LMUL` values.

## 5. Random programs against Spike

Random programs run at the same time on the RTL and on Spike, configured as RV32IMAC with Zve32x and `VLEN` = 128. After every instruction
the bench compares the address, the register result, the memory writes, the trap state, all 32 vector registers, `vl` and `vtype`.

The generator writes straight code, branches, loops, calls, self-modified code, multiplications and divisions, compressed instructions,
aligned and misaligned loads and stores, atomics and `LR`/`SC` pairs, CSR accesses, undefined codes, traps and interrupts.
Timer, software and external interrupts arrive at random times; many of them directly after the CSR write or `MRET` that enables them.
A third of the straight code is vector code: all RVV instructions of the core with legal and illegal register groups, masks,
short vectors, vector CSRs, and settings that set `vill`. The programs reset `mstatus.VS` to Initial from time to time, so that the Dirty state is checked.

| Configuration | Seeds | Instructions | Differences |
| :--- | :---: | ---: | ---: |
| Memories without wait states | 1000 – 1499, 8,000 instructions each | 4,000,000 | 0 |
| Random wait states on both memory ports | 1000 – 1499, 8,000 instructions each | 4,000,000 | 0 |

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

Differences that the specification allows are accepted and counted by name: a failing `SC` after another store, atomic or trap of
the hart, the exception type of misaligned atomics, `mtvec` with direct mode, `marchid`, cycle counters, interrupt lines in `mip`, `misa.X`, and
`mstatus.VS`, which Spike also sets to Dirty for vector stores and `vmv.x.s`.

A round of the same size on the same RTL, before the generator reset `mstatus.VS`, also ended with 0 differences.

## 6. Upstream riscv-tests

Commit `d11abcf`, physical memory, GCC 14.2.0.

| Group | Passed |
| :--- | :---: |
| rv32ui | 43 / 43 |
| rv32um | 8 / 8 |
| rv32ua | 10 / 10 |
| rv32uc | 1 / 1 |
| rv32mi | 14 / 16 |
| **Total** | **76 / 78** |

| Program | Reason |
| :--- | :--- |
| `rv32mi/breakpoint` | For cores with trigger registers |
| `rv32mi/pmpaddr` | For cores with physical memory protection |

## 7. Custom SIMD unit test

`tb/tb_mist_ep1_valu.sv` drives the vector unit alone. It loads operands with `VLOAD` and compares the results with a separately written reference.

| | |
| :--- | ---: |
| Operand sets, random and extreme values | 20,000 |
| Lane-wise operations | 12 |
| Lane results | 960,000 |
| `VDOT`, element sum, `VMV.X.S` | 60,000 |
| Results in total | 1,020,000 |
| Wrong | 0 |

## 8. 32-bit NTT on the board

The negacyclic NTT of the HERV library (q = 1073479681) runs on the Arty A7-100T at 100 MHz with 128 KB of data memory. The program compares every result with a plain
transform computed on the board. Sizes 64, 128, 256, 512, 1024, 2048 and 4096; forward and inverse transform, element-wise add, subtract, multiply, and
polynomial products, each with scalar and with vector code: 0 wrong results.

| n = 4096 | Scalar code, cycles | Vector code, cycles | Ratio |
| :--- | ---: | ---: | :---: |
| Forward transform | 968,835 | 235,089 | 4.12 |
| Inverse transform | 929,826 | 234,330 | 3.97 |
| Element-wise add | 84,000 | 35,882 | 2.34 |
| Element-wise subtract | 81,939 | 35,886 | 2.28 |
| Element-wise multiply | 205,106 | 52,276 | 3.92 |
| Polynomial product | 3,072,701 | 756,784 | 4.06 |

This design meets 100 MHz with +0.310 ns setup and +0.049 ns hold slack. More sizes: [fpga/arty_bench/README.md](fpga/arty_bench/README.md).

## 9. Check of all instruction codes

Every 32-bit code (all 2^30 codes with the low bits 11) and every 16-bit code goes through the decode logic of the core. The illegal-instruction
signal is compared with the specification, taken from `riscv-opcodes`; for the standard scalar and
floating-point instructions this reference was itself compared with Spike, code by code.

| | |
| :--- | :--- |
| RTL | `e0b420d`, rtl identical to the tested commit |
| Declared instructions | RV32IMAC, Zicsr, Zifencei, vector instructions of the README |
| Configuration | Machine mode, `vtype` e32 with m1 and with m2 |
| Undefined codes that run | 0 |
| Legal codes that trap | 0 |

## 10. Test bench quality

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
| An interrupt cancels arithmetic in the background | yes | – |
| A store does not wait for a busy memory | with wait states | no |

Negative controls in the regression: a debugger write that is left out, and a skipped order number in the RVFI trace. Both are reported.

## 11. Benchmarks on the board

Method: Digilent Arty A7-100T, program and data in block RAM, xPack GCC 14.2.0, `-march=rv32im_zicsr`. CoreMark uses the unmodified EEMBC sources
(MD5 sums checked) with the performance seeds; Dhrystone is built without inlining. Each run is timed by the cycle counter of the SoC and by
the PC that receives the report.

| | CoreMark | Dhrystone 2.1 |
| :--- | :---: | :---: |
| Score | **184.2 CoreMark**, 1.842 per MHz | **75.2 DMIPS**, 0.752 per MHz |
| Iterations | 5,000 | 500,000 |
| Cycles | 2,713,867,761 | 378,500,039 |
| Time from the cycle counter | 27.14 s | 3.79 s |
| Time measured by the PC | 27.14 s | 3.79 s |
| Result check | Checksums correct | Correct |

The scores are computed from the cycle counts and rounded.

Compiler options, CoreMark: `-O3 -funroll-all-loops -finline-limit=10000 --param max-inline-insns-auto=200 -mbranch-cost=1 -fno-code-hoisting
-fno-if-conversion2`. Dhrystone: `-O3 -fno-inline -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`.

## 12. FPGA implementation

AMD Vivado 2023.2, `xc7a100tcsg324-1` (slowest speed grade), benchmark design with block RAM, after place and route.

| | |
| :--- | :--- |
| Clock | 100 MHz, timing met |
| Setup slack | +0.448 ns |
| Hold slack | +0.086 ns |

| Part | LUTs | of these memory | Registers | DSP | RAMB36 / RAMB18 |
| :--- | ---: | ---: | ---: | :---: | :---: |
| Benchmark design | 5,239 | 308 | 2,477 | 20 | 24 / 0 |
| CSR file, part of the scalar core | 576 | 0 | 332 | 0 | 0 / 0 |
| Multiply and divide, part of the scalar core | 294 | 0 | 160 | 4 | 0 / 0 |
| Vector unit | 3,031 | 264 | 1,522 | 16 | 0 / 0 |
| Vector registers, part of the vector unit | 459 | 264 | 8 | 0 | 0 / 0 |

The core alone, scalar core and vector unit, uses 5,183 LUTs (308 of them as memory), 2,336 registers and 20 DSP blocks; the scalar core in it uses 2,145 LUTs,
814 registers and 4 DSP blocks.

## 13. Tool versions

| Round | Verilator | RISC-V GCC | Commit | Regression |
| :--- | :--- | :--- | :---: | :---: |
| Main round | 5.036 | 14.2.0 | `dfe4559` | 4 / 4 |
| Versions of the GitHub workflow (Ubuntu 24.04) | 5.020 | 13.2 | `e0b420d` | 4 / 4 |

## 14. Errors found and fixed

| Error | Found by | Fixed in |
| :--- | :--- | :---: |
| `vsetvli` with `x0`, unchecked `vtype`, masked stores that ignored the mask, undefined vector codes without a trap, custom instructions limited to 8 registers | RVV rule program | `a77b0ab` |
| CSR and trap rules: 121 of 145 architecture tests passed before, 145 after | Architecture tests | `a77b0ab` |
| `mcycle` and `minstret` could not be written | `riscv-tests` | `4e2c0a5` |
| `mstatus.MPP` accepted modes that the core does not implement | `riscv-tests` | `4e2c0a5` |

## 15. Reproducing the results

```bash
./run_tests.sh                                                # regression
verif/act/run.sh <vtop> <elf dir> <results file>              # architecture tests
verif/spike/run.sh <spike> <spike build> <work dir> 1000 500 8000   # comparison with Spike
HERV=<path> fpga/arty_bench/bench.sh -b ntt                   # NTT on the board
```

Set-up of the reference models: [verif/README.md](verif/README.md). Board: [fpga/arty_bench/README.md](fpga/arty_bench/README.md).
