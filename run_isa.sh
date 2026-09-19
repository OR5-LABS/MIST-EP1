#!/usr/bin/env bash
# run_isa.sh -- build & run the OFFICIAL riscv-tests suites for the ISA Sharanga
# claims (RV32IMAC + Zicsr): rv32ui rv32um rv32ua rv32uc rv32mi.
#
# Tests are built against the riscv-tests "p" environment adapted to the
# Sharanga SoC (third_party/compliance/env_p: image linked at DRAM_BASE
# 0x8000_0000, result written to the memory-mapped tohost register at
# 0x2000_0000) and run on the unmodified rtl/sharanga_soc.sv through
# tb/tb_sharanga_isa.sv.  PASS = tohost write of 1 with no testbench FAIL or
# TIMEOUT line.
#
# Tests that cannot run on this core/harness are listed in SKIP below with the
# reason and reported as SKIP -- never dropped silently.
#
# Usage: ./run_isa.sh [suite ...]      (default: all five suites above)
# Exits non-zero if any test fails to build, does not PASS, or if the negative
# control does not behave as designed.
set -uo pipefail
cd "$(dirname "$0")"
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
CMP=third_party/compliance; ENV=$CMP/env_p
SUITES="${*:-rv32ui rv32um rv32ua rv32uc rv32mi}"
OUT=build/isa
mkdir -p $OUT sim

# suite/test -> the reason it cannot run here (reported as SKIP, never dropped).
declare -A SKIP=(
  [rv32ui/fence_i]="self-modifying code: sharanga_soc has separate instruction and data memories (imem/dram), so a store cannot change a later instruction fetch"
  [rv32mi/pmpaddr]="the test states it assumes PMP is available; Sharanga instantiates gandiva_csr with PMP_REGIONS=0, so pmpaddr0 reads 0 and the test's granularity probe cannot run"
)

echo "== Compiling tb_sharanga_isa =="
"$IVL" -g2012 -I "$G" -I rtl -o sim/tb_sharanga_isa \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_csr.sv" "$G/gandiva_rvc.sv" \
  "$G/gandiva_immgen.sv" "$G/gandiva_branch.sv" \
  rtl/sharanga_vregfile.sv rtl/sharanga_valu.sv rtl/sharanga_core.sv \
  rtl/sharanga_soc.sv tb/tb_sharanga_isa.sv > $OUT/iverilog.log 2>&1
if [ ! -x sim/tb_sharanga_isa ]; then
  echo "ERROR: iverilog failed to build sim/tb_sharanga_isa (see $OUT/iverilog.log)"
  exit 1
fi

# build one test source -> .hex ; echoes nothing, returns non-zero on failure.
build_one() {  # $1 = tag, $2 = source, $3 = march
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
  # riscv-tests assembles the compressed suite with C enabled and every other
  # suite without it, so a non-C suite cannot accidentally pass on C encodings.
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
    res=$("$VVP" sim/tb_sharanga_isa +HEX=$OUT/$d-$t.hex 2>&1); vrc=$?
    echo "$res" > $OUT/$d-$t.sim.log
    if [ "$vrc" = 0 ] && echo "$res" | grep -q '^\[TB\] PASS' \
       && ! echo "$res" | grep -qE '^\[TB\] (FAIL|TIMEOUT)'; then
      printf "  %-22s PASS\n" "$d/$t"; pass=$((pass+1))
    else
      why=$(echo "$res" | grep -oE '\[TB\] (FAIL|TIMEOUT).*' | head -1)
      printf "  %-22s FAIL [%s; vvp exit %s]\n" "$d/$t" "${why:-no verdict}" "$vrc"
      fail=$((fail+1)); failed="$failed $d/$t"
    fi
  done
done
echo "==== ISA: $pass passed, $fail failed, $skip skipped of $((pass+fail+skip)) (p env) ===="

# Negative control: rv32ui/add with test 2's expected sum corrupted (0 -> 1)
# must be reported by the core as riscv-test 2 failing (tohost = (2<<1)|1 = 5).
# This proves the harness really executes the test bodies -- a broken
# environment that jumped straight to RVTEST_PASS would be caught here.
neg_ok=0
sed 's/TEST_RR_OP( 2,  add, 0x00000000, 0x00000000, 0x00000000 )/TEST_RR_OP( 2,  add, 0x00000001, 0x00000000, 0x00000000 )/' \
  $CMP/riscv-tests/isa/rv64ui/add.S > $OUT/neg_add_body.S
mkdir -p $OUT/negctl/rv64ui && cp $OUT/neg_add_body.S $OUT/negctl/rv64ui/add.S
sed "s|\.\./rv64ui/add\.S|$PWD/$OUT/negctl/rv64ui/add.S|" \
  $CMP/riscv-tests/isa/rv32ui/add.S > $OUT/neg_add.S
if ! cmp -s $OUT/neg_add_body.S $CMP/riscv-tests/isa/rv64ui/add.S \
   && build_one neg_add $OUT/neg_add.S rv32ima_zicsr_zifencei; then
  "$VVP" sim/tb_sharanga_isa +HEX=$OUT/neg_add.hex > $OUT/neg_add.sim.log 2>&1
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
