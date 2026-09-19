# Sharanga

**Vector / SIMD RV32IMAC core**. Part of the OR5 Labs AstraV core family.

[![CI](https://github.com/OR5-LABS/sharanga/actions/workflows/ci.yml/badge.svg)](https://github.com/OR5-LABS/sharanga/actions/workflows/ci.yml)

> **Status: research prototype.** It builds, passes its own self-checking
> simulations, and passes the official riscv-tests ISA suites for the scalar ISA
> it claims (see [Test status](#test-status) and
> [ISA test results](#isa-test-results)). It has not been through
> riscv-arch-test/RISCOF, formal verification or silicon, and is not yet
> production-ready.

## Purpose

The family's data-parallel core: a scalar RV32IMAC core with a 128-bit vector
unit.

| | |
|---|---|
| ISA | RV32IMAC + Zicsr, plus custom-0 packed-SIMD ops and an RVV 1.0 subset |
| Specialty | Data-parallel loops on 4 x int32 lanes. |
| License | MIT |

## Microarchitecture

- Multi-cycle scalar core (no pipeline hazards), machine mode only.
- 32 x 128-bit vector registers (`rtl/sharanga_vregfile.sv`) and a 4-lane
  int32 SIMD datapath.
- Legacy custom-0 ops over `v0..v7`: VADD, VSUB, VMUL, VXOR, VLOAD, VSTORE,
  VDOT, VMV.X.S.
- RVV 1.0 subset at VLEN=128 / SEW=32 / LMUL in {1,2}: `vsetvli`, `vsetivli`,
  `vle32.v`, `vse32.v`, `vadd.vv`, `vmul.vv`, `vmacc.vv`, `vmv.v.x`,
  `vmv.x.s`, `vmseq.vv`, `vmerge.vvm`. This is a subset, not a compliant RVV
  implementation — see [Known limitations](#known-limitations).

## Build and test

Requirements: Icarus Verilog 12, Python 3 (standard library only — the
directed test programs are assembled by the scripts in `programs/`), and a
RISC-V GCC, which `run_isa.sh` uses to assemble the official riscv-tests.
Scripts look for `riscv-none-elf-gcc` on `PATH`, or in the
directory given by `RISCV_TC`. On Ubuntu, `gcc-riscv64-unknown-elf` works once
aliased to the `riscv-none-elf-` prefix (see `.github/workflows/ci.yml`).

```bash
./run_tests.sh             # run every test and compare with tests/expected.txt
./run_tests.sh --baseline  # re-record the baseline after an intended change

./build.sh                 # scalar + vector self-checking smokes
./build.sh cosim           # add golden-model retire-trace co-simulation
./run_debug.sh             # Debug-Module self-check
./run_isa.sh               # official riscv-tests (rv32ui/um/ua/uc/mi)
./run_negative.sh          # exercise the deliberate negative controls
```

`run_tests.sh` compares each script's exit code and PASS/FAIL verdict counts
with the recorded baseline. Each test script also checks the verdict itself and
exits non-zero when a run reports FAIL, TIMEOUT or no verdict at all — the
simulator cannot be trusted to do it, because a testbench that ends with
`$finish` exits 0 even after printing FAIL. The baseline deliberately records
FAIL lines for `run_negative.sh`, whose runs are designed to fail.

## Test status

Recorded in an Ubuntu 24.04 container (Icarus Verilog 12, RISC-V GCC 13.2) on
20 September 2026, as `tests/expected.txt`.

| Script | Exit | PASS lines | FAIL lines | Result |
|---|---|---|---|---|
| `build.sh` | 0 | 3 | 0 | Pass (scalar smoke, packed-SIMD smoke, RVV subset test) |
| `run_debug.sh` | 0 | 2 | 0 | Pass (Debug-Module self-check) |
| `run_isa.sh` | 0 | 75 | 0 | Pass (official riscv-tests) |
| `run_negative.sh` | 0 | 0 | 7 | Pass (both negative controls caught) |

## ISA test results

`run_isa.sh` builds the official [riscv-tests](https://github.com/riscv-software-src/riscv-tests)
sources vendored in `third_party/compliance/riscv-tests/` against the
riscv-tests "p" environment adapted to this SoC
(`third_party/compliance/env_p/`: image linked at `DRAM_BASE` `0x8000_0000`,
result written to the memory-mapped tohost register at `0x2000_0000`) and runs
them on the unmodified `rtl/sharanga_soc.sv` through `tb/tb_sharanga_isa.sv`.

| Suite | Passed | Failed | Skipped | Of |
|---|---|---|---|---|
| `rv32ui` | 41 | 0 | 1 | 42 |
| `rv32um` | 8 | 0 | 0 | 8 |
| `rv32ua` | 10 | 0 | 0 | 10 |
| `rv32uc` | 1 | 0 | 0 | 1 |
| `rv32mi` | 15 | 0 | 1 | 16 |
| **Total** | **75** | **0** | **2** | **77** |

Skipped tests, with the reason `run_isa.sh` prints for each (no test is
silently dropped):

| Test | Reason |
|---|---|
| `rv32ui/fence_i` | self-modifying code: `sharanga_soc` has separate instruction and data memories, so a store cannot change a later instruction fetch |
| `rv32mi/pmpaddr` | the test states it assumes PMP is available; Sharanga instantiates `gandiva_csr` with `PMP_REGIONS=0`, so `pmpaddr0` reads 0 and the test's granularity probe cannot run |

`run_isa.sh` also runs a negative control: `rv32ui/add` rebuilt with test 2's
expected sum corrupted must be reported by the core as riscv-test 2 failing
(tohost = 5). That control is checked on every run, so a harness that jumped
straight to the pass path could not go unnoticed.

## Known limitations

- **Unimplemented CSRs do not trap.** Reads of a CSR this core does not model
  return 0 and writes are ignored, instead of raising an illegal-instruction
  exception. Some rv32mi tests therefore take their "feature not implemented"
  path (for example `rv32mi/breakpoint`, which passes by detecting that no
  debug trigger is present).
- **No PMP, no User mode, no Supervisor mode.** `gandiva_csr` is instantiated
  with `PMP_REGIONS=0` and `U_MODE=0`; the core runs entirely in machine mode.
  `rv32mi/pmpaddr` is skipped for this reason.
- **Misaligned loads and stores are completed in hardware** (a second memory
  beat), not trapped. The official tests accept either behavior, but software
  that relies on an address-misaligned exception will not see one.
- **Separate instruction and data memories.** `sharanga_soc` exposes an `imem`
  for fetch and a `dram` for data; `FENCE.I` cannot make a store visible to
  fetch, so `rv32ui/fence_i` is skipped.
- **The vector units are not compliance-tested.** The custom-0 packed-SIMD ops
  and the RVV 1.0 subset are covered only by the directed self-checking
  programs in `programs/` (`build_vsmoke.py`, `build_rvv.py`), whose golden
  values are computed in Python at build time. The RVV subset implements a
  small selection of instructions at VLEN=128/SEW=32/LMUL<=2 and is not a
  conformant RVV implementation; there is no vector compliance suite here.
- No riscv-arch-test (RISCOF) results, riscv-formal proofs, coverage data,
  FPGA timing closure or ASIC results are published yet. `tb_sharanga_rvfi.sv`
  checks RVFI channel self-consistency in simulation; it is not a formal proof.

## Vendored dependencies

- Stateless datapath leaf cells and the M-mode CSR file from the AstraV-era
  Gandiva (ALU, multiply/divide, register file, immediate generator, CSR file
  and related packages) are vendored in `shared/gandiva/rtl/`. They are an
  older snapshot, are **not** kept in sync with
  [OR5-LABS/gandiva](https://github.com/OR5-LABS/gandiva), and carry
  Sharanga-local fixes: `gandiva_csr.sv` now implements writable
  `mcycle`/`minstret` (a write suppresses that instruction's own increment) and
  treats `mstatus.MPP` as WARL, both of which the rv32mi tests require.
- The co-simulation driver `cosim.py` and golden RV32IM model are vendored in
  `shared/tools/`.
- The official riscv-tests sources and the adapted "p" environment are
  vendored in `third_party/` — see
  [`third_party/README.md`](third_party/README.md) for exactly what was copied
  and what was changed, and
  `third_party/compliance/riscv-tests/LICENSE` for their BSD license.

## Design notes

The original author notes are in [`docs/design-notes.md`](docs/design-notes.md).
They have not been re-verified; where they disagree with this README, this
README and the tests are authoritative.

## The AstraV family

See [or5.org](https://or5.org) and the other OR5-LABS repositories. Each core
has a distinct role; pick the one whose purpose matches your workload.

## License

MIT. See [LICENSE](LICENSE).
