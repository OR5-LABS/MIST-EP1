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

## 32-bit NTT and polynomial products

`-b ntt` runs the 32-bit negacyclic NTT of the HERV library (q = 1073479681), its element-wise arithmetic, and whole
products of polynomials in Z_q[X]/(X^n + 1): two forward NTTs, a multiplication and an inverse NTT. The board checks
the results: the NTTs and the element-wise functions against plain code; the products against directly computed
coefficients, all for n = 64 and nine for longer ones, and the vector result must equal the scalar result.
Measured at 40 MHz, code and data in block RAM, GCC 14.2.0, RTL `e31a9f1`, in cycles, for n = 4096:

| | Scalar | Vector | Ratio |
| :--- | ---: | ---: | ---: |
| Forward NTT | 968,835 | 177,547 | 5.46 |
| Inverse NTT | 929,826 | 177,428 | 5.24 |
| Multiplication | 205,106 | 39,476 | 5.20 |
| Addition | 84,000 | 27,178 | 3.09 |
| Subtraction | 81,939 | 27,182 | 3.01 |
| Polynomial product | 3,072,701 | 571,998 | 5.37 |

The core takes 11,210 LUTs and 52 DSP blocks and meets 40 MHz with 0.130 ns to spare.
Logs, with n = 64 to 4096: `results/ntt_40MHz.uart.txt`, `results/implementation_ntt_40MHz.txt`.
