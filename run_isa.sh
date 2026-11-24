#!/usr/bin/env bash
# run_isa.sh -- build & run the OFFICIAL riscv-tests suites for MIST-EP1
# (RV32IMAC + Zicsr): rv32ui rv32um rv32ua rv32uc rv32mi via cycle-accurate Verilator.
set -uo pipefail
cd "$(dirname "$0")"

TC="${RISCV_TC:-}"
GCC=""
OBJCOPY=""
if [[ -n "$TC" && -x "$TC/riscv-none-elf-gcc" ]]; then
  GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
elif [[ -n "$TC" && -x "$TC/riscv64-unknown-elf-gcc" ]]; then
  GCC="$TC/riscv64-unknown-elf-gcc"; OBJCOPY="$TC/riscv64-unknown-elf-objcopy"
elif command -v riscv-none-elf-gcc &>/dev/null; then
  GCC=$(command -v riscv-none-elf-gcc); OBJCOPY=$(command -v riscv-none-elf-objcopy)
elif command -v riscv64-unknown-elf-gcc &>/dev/null; then
  GCC=$(command -v riscv64-unknown-elf-gcc); OBJCOPY=$(command -v riscv64-unknown-elf-objcopy)
elif command -v riscv64-elf-gcc &>/dev/null; then
  GCC=$(command -v riscv64-elf-gcc); OBJCOPY=$(command -v riscv64-elf-objcopy)
elif command -v riscv32-unknown-elf-gcc &>/dev/null; then
  GCC=$(command -v riscv32-unknown-elf-gcc); OBJCOPY=$(command -v riscv32-unknown-elf-objcopy)
fi

if [[ -z "$GCC" ]]; then
  echo "ERROR: RISC-V GCC not found."
  exit 1
fi

VERILATOR="${VERILATOR:-verilator}"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/three_sipp_esr/rtl
CMP=third_party/compliance; ENV=$CMP/env_p
SUITES="${*:-rv32ui rv32um rv32ua rv32uc rv32mi}"
OUT=build/isa
mkdir -p $OUT sim

declare -A SKIP=(
  [rv32ui/fence_i]="self-modifying code: mist_ep1_soc has separate instruction and data memories (imem/dram)"
  [rv32mi/pmpaddr]="PMP_REGIONS=0 in this configuration"
)

echo "== Building tb_mist_ep1_isa with Verilator =="
if [ ! -x sim/Vtb_mist_ep1_isa ]; then
  $VERILATOR --binary --timing -Wno-lint -Wno-UNOPTFLAT -Wno-fatal \
    -I"$G" -Irtl \
    "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_regfile.sv" \
    "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_csr.sv" "$G/three_sipp_esr_rvc.sv" \
    "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_branch.sv" "$G/three_sipp_esr_decode.sv" \
    rtl/mist_ep1_vregfile.sv rtl/mist_ep1_valu.sv rtl/mist_ep1_core.sv \
    rtl/mist_ep1_soc.sv tb/tb_mist_ep1_isa.sv --top-module tb_mist_ep1_isa \
    -o "$(pwd)/sim/Vtb_mist_ep1_isa" > $OUT/verilator_build.log 2>&1 || true
fi

SIM_RUNNER=""
if [[ -x sim/Vtb_mist_ep1_isa ]]; then
  SIM_RUNNER="./sim/Vtb_mist_ep1_isa"
else
  echo "Verilator binary not found, falling back to Icarus..."
  "$IVL" -g2012 -I "$G" -I rtl -o sim/tb_mist_ep1_isa \
    "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_regfile.sv" \
    "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_csr.sv" "$G/three_sipp_esr_rvc.sv" \
    "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_branch.sv" \
    rtl/mist_ep1_vregfile.sv rtl/mist_ep1_valu.sv rtl/mist_ep1_core.sv \
    rtl/mist_ep1_soc.sv tb/tb_mist_ep1_isa.sv > $OUT/iverilog.log 2>&1
  SIM_RUNNER="$VVP sim/tb_mist_ep1_isa"
fi

build_one() {
  $GCC -march="$3" -mabi=ilp32 -static -mcmodel=medany -fvisibility=hidden \
       -nostdlib -nostartfiles -Wl,--no-relax \
       -I $ENV -I $CMP/riscv-tests/isa/macros/scalar -T $ENV/link.ld \
       "$2" -o $OUT/$1.elf 2> $OUT/$1.cc.log || return 1
  $OBJCOPY -O binary $OUT/$1.elf $OUT/$1.bin || return 1
  python3 tools/bin2hex.py $OUT/$1.bin $OUT/$1.hex > /dev/null || return 1
  return 0
}

pass=0; fail=0; skip=0; failed=""
for d in $SUITES; do
  case "$d" in
    rv32uc) MARCH=rv32imac_zicsr_zifencei ;;
    *)      MARCH=rv32ima_zicsr_zifencei  ;;
  esac
  for src in $CMP/riscv-tests/isa/$d/*.S; do
    [ -f "$src" ] || continue
    t=$(basename "$src" .S)
    if [ -n "${SKIP[$d/$t]+x}" ]; then
      printf "  %-22s SKIP (%s)\n" "$d/$t" "${SKIP[$d/$t]}"; skip=$((skip+1)); continue
    fi
    if ! build_one "$d-$t" "$src" "$MARCH"; then
      printf "  %-22s FAIL [build error, see %s]\n" "$d/$t" "$OUT/$d-$t.cc.log"
      fail=$((fail+1)); failed="$failed $d/$t"; continue
    fi
    res=$($SIM_RUNNER +HEX=$OUT/$d-$t.hex 2>&1)
    echo "$res" > $OUT/$d-$t.sim.log
    if echo "$res" | grep -q '\[TB\] PASS' && ! echo "$res" | grep -qE '\[TB\] (FAIL|TIMEOUT)'; then
      printf "  %-22s PASS\n" "$d/$t"; pass=$((pass+1))
    else
      why=$(echo "$res" | grep -oE '\[TB\] (FAIL|TIMEOUT).*' | head -1)
      printf "  %-22s FAIL [%s]\n" "$d/$t" "${why:-no verdict}"
      fail=$((fail+1)); failed="$failed $d/$t"
    fi
  done
done
echo "==== ISA: $pass passed, $fail failed, $skip skipped of $((pass+fail+skip)) (p env) ===="

# Negative control
neg_ok=0
sed 's/TEST_RR_OP( 2,  add, 0x00000000, 0x00000000, 0x00000000 )/TEST_RR_OP( 2,  add, 0x00000001, 0x00000000, 0x00000000 )/' \
  $CMP/riscv-tests/isa/rv64ui/add.S > $OUT/neg_add_body.S
mkdir -p $OUT/negctl/rv64ui && cp $OUT/neg_add_body.S $OUT/negctl/rv64ui/add.S
sed "s|\.\./rv64ui/add\.S|$PWD/$OUT/negctl/rv64ui/add.S|" \
  $CMP/riscv-tests/isa/rv32ui/add.S > $OUT/neg_add.S
if ! cmp -s $OUT/neg_add_body.S $CMP/riscv-tests/isa/rv64ui/add.S \
   && build_one neg_add $OUT/neg_add.S rv32ima_zicsr_zifencei; then
  $SIM_RUNNER +HEX=$OUT/neg_add.hex > $OUT/neg_add.sim.log 2>&1
  grep -q 'tohost write: 0x00000005' $OUT/neg_add.sim.log && neg_ok=1
fi
if [ $neg_ok = 1 ]; then
  echo "negative control (corrupted rv32ui/add test 2): correctly reported tohost=5"
else
  echo "negative control UNEXPECTED: corrupted rv32ui/add was not reported as riscv-test 2 failing"
  failed="$failed negative-control"
fi

if [ -n "$failed" ]; then echo "FAILED:$failed"; exit 1; fi
[ "$pass" -gt 0 ] || { echo "ERROR: no tests ran"; exit 1; }
exit 0
