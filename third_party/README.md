# Vendored third-party sources

## `compliance/riscv-tests/`

The official RISC-V ISA test sources from
[riscv-software-src/riscv-tests](https://github.com/riscv-software-src/riscv-tests),
under the 3-clause BSD license in [`compliance/riscv-tests/LICENSE`](compliance/riscv-tests/LICENSE).

Only the suites `run_isa.sh` runs are vendored, plus the RV64 test bodies the
RV32 wrappers `#include` and the shared assembler macros:

| Path | Contents |
|---|---|
| `isa/rv32ui/`, `isa/rv32um/`, `isa/rv32ua/`, `isa/rv32uc/`, `isa/rv32mi/` | the RV32 test wrappers that are actually run |
| `isa/rv64ui/`, `isa/rv64ua/`, `isa/rv64uc/`, `isa/rv64mi/`, `isa/rv64si/` | only the test bodies those wrappers include (every other file was removed) |
| `isa/macros/scalar/test_macros.h` | the shared `TEST_*` assembler macros |

The sources are unmodified.

## `compliance/env_p/`

The riscv-tests "p" (physical memory, no virtual memory) environment, adapted
to the Sharanga SoC. `riscv_test.h` follows `riscv-test-env/p/riscv_test.h`
(same reset sequence, same weak `mtvec_handler`/`stvec_handler` hooks, same
ecall-based pass/fail protocol) with these changes, which are also listed in
the header's own comment:

- the result is written with a 32-bit `sw` to the SoC's memory-mapped tohost
  register at `0x2000_0000`, which `tb/tb_sharanga_isa.sv` watches, instead of
  to a `tohost` symbol polled by a host;
- `RVTEST_RV32M` / `RVTEST_RV32S` are provided alongside the RV64 names,
  because the rv32mi wrappers map `RVTEST_RV64S` onto `RVTEST_RV32M`;
- `link.ld` places the image at `0x8000_0000` (the SoC's `DRAM_BASE`).

`encoding.h` is the unmodified riscv-tests header and is covered by the same
BSD license.
