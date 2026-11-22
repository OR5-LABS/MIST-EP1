#!/usr/bin/env bash
# ============================================================================
# build.sh — build & run Sharanga (RV32IMAC + Vector/SIMD).
#
#   ./build.sh [sim|coremark|dhrystone|bench|isa|rvfi|rvfi neg|cosim|clean]
#
#   sim / default   build & run scalar, vector, and RVV 1.0 smoke tests via Verilator
#   coremark        run CoreMark 1.0 benchmark (10 iterations via Verilator)
#   dhrystone       run Dhrystone 2.1 benchmark (cycle-accurate Verilator)
#   bench           run full Verilator benchmark suite (CoreMark + Dhrystone + report)
#   isa             run official Berkeley riscv-tests ISA suite
#   rvfi            run RVFI self-check (or negative control with 'neg')
#   cosim           run scalar golden co-simulation
#   clean           remove simulation and build artifacts
# ============================================================================
set -euo pipefail
cd "$(dirname "$0")"

ACTION="${1:-sim}"
PYTHON="${PYTHON:-$(command -v python3 || command -v python)}"
VERILATOR="${VERILATOR:-verilator}"
IVL="${IVERILOG:-iverilog}"
VVP="${VVP:-vvp}"
G=shared/gandiva/rtl

if [[ "$ACTION" == "clean" ]]; then
  rm -rf sim programs/build *.vcd build/isa obj_dir
  make -C bench clean 2>/dev/null || true
  echo "Cleaned build and simulation artifacts."
  exit 0
fi

mkdir -p sim programs/build

# ---- Benchmark Targets -----------------------------------------------------
if [[ "$ACTION" == "dhrystone" ]]; then
  bash dhrystone/run_dhrystone.sh
  exit $?
fi

if [[ "$ACTION" == "coremark" ]]; then
  bash coremark/run_coremark_10.sh
  exit $?
fi

if [[ "$ACTION" == "bench" ]]; then
  echo "Running Sharanga benchmark suite (CoreMark + Dhrystone) via Verilator..."
  make -C bench all \
    ${ITERATIONS:+ITERATIONS="$ITERATIONS"} \
    ${NUM_RUNS:+NUM_RUNS="$NUM_RUNS"}
  exit $?
fi

if [[ "$ACTION" == "isa" ]]; then
  bash run_isa.sh
  exit $?
fi

# ---- RVFI Target -----------------------------------------------------------
if [[ "$ACTION" == "rvfi" ]]; then
  "$PYTHON" programs/build_smoke.py
  echo "== RVFI self-check (single-channel; multi-cycle retire) =="
  "$IVL" -g2012 -DRISCV_FORMAL -I "$G" -I rtl -o sim/tb_sharanga_rvfi \
    "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
    "$G/gandiva_muldiv.sv" "$G/gandiva_csr.sv" "$G/gandiva_rvc.sv" \
    "$G/gandiva_immgen.sv" "$G/gandiva_branch.sv" \
    rtl/sharanga_vregfile.sv rtl/sharanga_valu.sv rtl/sharanga_core.sv rtl/sharanga_soc.sv \
    tb/tb_sharanga_rvfi.sv
  if [[ "${2:-}" == "neg" ]]; then
    echo "== NEGATIVE CONTROL (expect RVFI: FAIL) =="
    set +e
    out="$("$VVP" sim/tb_sharanga_rvfi +IMEM=programs/build/smoke.hex +NEG=1 2>&1)"
    set -e
    printf '%s\n' "$out"
    if echo "$out" | grep -q '^RVFI: FAIL'; then
      exit 0
    else
      echo "ERROR: RVFI negative control failed to report RVFI: FAIL"
      exit 1
    fi
  else
    set +e
    out="$("$VVP" sim/tb_sharanga_rvfi +IMEM=programs/build/smoke.hex 2>&1)"
    set -e
    printf '%s\n' "$out"
    if echo "$out" | grep -q '^RVFI: PASS' && ! echo "$out" | grep -q '^RVFI: FAIL'; then
      exit 0
    else
      echo "ERROR: RVFI self-check failed"
      exit 1
    fi
  fi
fi

# ---- Default / Sim Target (Verilator-First) --------------------------------
echo "Generating test images..."
"$PYTHON" programs/build_smoke.py
"$PYTHON" programs/build_vsmoke.py
"$PYTHON" programs/build_rvv.py

echo "Building Sharanga simulation model with Verilator..."
$VERILATOR --binary --timing -Wno-lint -Wno-UNOPTFLAT -Wno-fatal \
  -I"$G" -Irtl \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_csr.sv" "$G/gandiva_rvc.sv" \
  "$G/gandiva_immgen.sv" "$G/gandiva_branch.sv" "$G/gandiva_decode.sv" \
  rtl/sharanga_vregfile.sv rtl/sharanga_valu.sv rtl/sharanga_core.sv rtl/sharanga_soc.sv \
  tb/tb_sharanga.sv --top-module tb_sharanga -o "$(pwd)/sim/Vtb_sharanga" > sim/verilator_build.log 2>&1 || {
    echo "Verilator build failed, falling back to Icarus Verilog..."
    "$IVL" -g2012 -I "$G" -I rtl -o sim/tb_sharanga \
      "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
      "$G/gandiva_muldiv.sv" "$G/gandiva_csr.sv" \
      "$G/gandiva_immgen.sv" "$G/gandiva_branch.sv" "$G/gandiva_rvc.sv" \
      rtl/sharanga_vregfile.sv rtl/sharanga_valu.sv rtl/sharanga_core.sv rtl/sharanga_soc.sv \
      tb/tb_sharanga.sv
}

SIM_RUNNER=""
if [[ -x sim/Vtb_sharanga ]]; then
  SIM_RUNNER="./sim/Vtb_sharanga"
else
  SIM_RUNNER="$VVP sim/tb_sharanga"
fi

echo "== Scalar smoke =="
$SIM_RUNNER +IMEM=programs/build/smoke.hex | tee sim/smoke.log
if ! grep -q '^\[TB\] PASS' sim/smoke.log || grep -qE '^\[TB\] (FAIL|TIMEOUT)|^FATAL' sim/smoke.log; then
  echo "ERROR: scalar smoke failed"; exit 1
fi

echo "== Vector smoke (legacy packed-SIMD) =="
$SIM_RUNNER +IMEM=programs/build/vsmoke.hex | tee sim/vsmoke.log
if ! grep -q '^\[TB\] PASS' sim/vsmoke.log || grep -qE '^\[TB\] (FAIL|TIMEOUT)|^FATAL' sim/vsmoke.log; then
  echo "ERROR: vector smoke failed"; exit 1
fi

echo "== RVV 1.0 subset directed test =="
$SIM_RUNNER +IMEM=programs/build/rvv.hex | tee sim/rvv.log
if ! grep -q '^\[TB\] PASS' sim/rvv.log || grep -qE '^\[TB\] (FAIL|TIMEOUT)|^FATAL' sim/rvv.log; then
  echo "ERROR: RVV subset test failed"; exit 1
fi

if [[ "$ACTION" == "cosim" ]]; then
  echo "== Scalar golden co-simulation =="
  VVP="$VVP" "$PYTHON" shared/tools/cosim.py \
      --hex programs/build/smoke.hex --sim sim/tb_sharanga
fi
