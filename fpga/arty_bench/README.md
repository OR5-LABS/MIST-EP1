# MIST-EP1 benchmarks on the Digilent Arty A7-100T

A minimal SoC around the core in this repository: 64 KB program and 32 KB data memory in block RAM,
a cycle counter and a UART. The core expects read data in the same cycle as the address, so the
block RAMs read on the falling clock edge.

```bash
./bench.sh -f 40            # CoreMark: firmware, bitstream, program, capture the board's report
./bench.sh -b dhrystone     # Dhrystone 2.1
HERV=<path> ./bench.sh -b ntt   # 32-bit NTT of the HERV library, scalar and vector code, 128 KB data memory

sw/build.sh coremark -n 10 -o build/cm.mem && ./sim.sh build/cm.mem    # same SoC in Verilator, no board
```

The report is timed twice: by the cycle counter of the SoC, and by the PC, which records when each UART
line arrives (`results/*.times.txt`).

`bench.sh` needs Vivado and `riscv-none-elf-gcc` on `PATH` and the board on USB. It stops if timing is not met.
Clocks: 10 to 120 MHz in steps of 5. CoreMark runs for more than 10 seconds, as its rules require.

The CoreMark sources (`core_*.c`, `coremark.h`) are the unmodified EEMBC files; the build checks their MD5 sums.
Only `sw/coremark/port/` is ours. CoreMark is (c) EEMBC; see [LICENSE.md](sw/coremark/LICENSE.md).

## 32-bit NTT

`-b ntt` runs the 32-bit negacyclic NTT of the HERV library (q = 1073479681) and compares every result with a plain
transform computed on the board. Measured at 40 MHz, code and data in block RAM, GCC 14.2.0, RTL `0d432f7`, in cycles:

| n | Forward, scalar | Forward, vector | Inverse, scalar | Inverse, vector |
| ---: | ---: | ---: | ---: | ---: |
| 256 | 44,314 | 24,290 | 42,598 | 22,046 |
| 1024 | 212,489 | 102,767 | 205,172 | 93,944 |
| 4096 | 992,600 | 435,086 (2.28x) | 958,734 | 399,952 (2.40x) |

The core with these vector instructions takes 11,351 LUTs and 52 DSP blocks and meets 40 MHz with 0.526 ns to spare.
Logs: `results/ntt_40MHz.uart.txt`, `results/implementation_ntt_40MHz.txt`.
