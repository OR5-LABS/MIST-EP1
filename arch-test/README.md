# RISC-V Architecture Test: MIST-EP1

Runs the official riscv-arch-test suite, tag 2.7.4 (legacy framework with
in-repo reference signatures), against the scalar RV32IMAC core of MIST-EP1.
The suite and its reference signatures are used unmodified; only the files in
this directory and `tb/tb_mist_ep1_arch.sv` are core specific.

## Run

    ./build.sh arch        # build the simulator and run all suites
    make arch              # same, via the top-level Makefile
    python3 arch-test/run_arch_test.py --suite C   # one suite (simulator must be built)

The runner uses `arch-test/riscv-arch-test` if it exists (for example a
symlink to a local checkout of the 2.7.4 tag) and otherwise runs
`git clone --branch 2.7.4` of the upstream repository. It needs
`riscv-none-elf-gcc` (or another riscv GCC with Zicsr support) and Verilator.
`arch-test/build/`, `riscv-arch-test`, `riscv-test-suite` and `riscv-test-env`
are git-ignored.

## Configuration tested

`mist_ep1_core` (reset PC 0) is instantiated directly on one unified
instruction+data RAM (2 MB) in `tb/tb_mist_ep1_arch.sv`, using the same
imem/dmem port protocol as `mist_ep1_soc`. `mist_ep1_soc` itself is not used
because its instruction memory is not writable by the data port, which would
make the Zifencei test impossible by construction. The vector unit and RVV
subset are not exercised. Signature words are dumped when the test stores to
tohost (0x2000_0000). Suites: I, M, C, privilege, Zifencei (march
rv32i/rv32im/rv32imc with Zicsr; Zifencei adds zifencei).

## Result

90 tests selected, 90 passed, 0 failed, 0 skipped.

`privilege/misalign-{lw,lh,lhu,sw,sh}-01`: the core implements hardware
misaligned loads/stores (second bus beat in states S_LOAD2/S_STORE2; there is
no load/store-address-misaligned exception cause). The upstream references
expect a trap, so the runner accepts, for those five tests only, the signature
of a correct hardware-misaligned execution (`HW_MISALIGNED_GOLDEN` in
`run_arch_test.py`, checked only after the upstream comparison fails;
`--no-hw-misaligned` disables it). Instruction-address misalignment tests
(misalign-b*/jal*/jalr) pass against the unmodified upstream references.

## Not covered by this suite version

riscv-arch-test 2.7.4 has rv32i_m suites I, M, C, F, K, Zifencei and privilege
only. There is no A (atomics) suite and no B/Zb* suite, so those extensions are
not covered here. The custom vector unit (custom-0 opcode) and the RVV subset are outside the scope of this suite.
