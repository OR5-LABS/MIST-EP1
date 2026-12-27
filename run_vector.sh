#!/usr/bin/env bash
# run_vector.sh - programs/rvv_rules.S: the RVV 1.0 rules for the vector instructions of this core, traps included;
# tb/tb_mist_ep1_valu.sv: the custom vector operations against a reference.
set -uo pipefail
cd "$(dirname "$0")"
G=shared/three_sipp_esr/rtl; mkdir -p sim programs/build; st=0
PRE=""; for p in ${RISCV_TC:+"$RISCV_TC/riscv-none-elf-"} riscv-none-elf- riscv64-unknown-elf- riscv64-elf- riscv32-unknown-elf-; do command -v "${p}gcc" > /dev/null && { PRE=$p; break; }; done
[ -n "$PRE" ] || { echo "ERROR: RISC-V GCC not found."; exit 1; }
V="${VERILATOR:-verilator} --binary --timing -j 2 -fno-life -Wno-fatal -Wno-lint"
$V --top-module tb_mist_ep1 -I"$G" -Irtl "$G"/three_sipp_esr_{pkg,alu,regfile,muldiv,csr,rvc,immgen,branch}.sv rtl/mist_ep1_{vregfile,valu,core,soc}.sv tb/tb_mist_ep1.sv --Mdir sim/rules > sim/rules.log 2>&1 || { tail -20 sim/rules.log; exit 1; }
"${PRE}gcc" -march=rv32imac_zicsr_zve32x_zvl128b -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax -Wl,-Ttext=0 programs/rvv_rules.S -o programs/build/rvv_rules.elf &&
"${PRE}objcopy" -O binary -j .text programs/build/rvv_rules.elf programs/build/rvv_rules.bin && python3 sw/bin2hex.py programs/build/rvv_rules.bin programs/build/rvv_rules.hex > /dev/null || exit 1
sim/rules/Vtb_mist_ep1 +IMEM=programs/build/rvv_rules.hex | grep '^\[TB\]' | tee sim/rvv_rules.txt; grep -q '^\[TB\] PASS' sim/rvv_rules.txt || st=1
$V --top-module tb_mist_ep1_valu rtl/mist_ep1_valu.sv tb/tb_mist_ep1_valu.sv --Mdir sim/valu > sim/valu.log 2>&1 || { tail -20 sim/valu.log; exit 1; }
sim/valu/Vtb_mist_ep1_valu | grep -v '^- ' | tee sim/valu.txt; grep -q '^VALU: PASS' sim/valu.txt || st=1
exit $st
