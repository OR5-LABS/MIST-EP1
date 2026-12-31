#!/usr/bin/env bash
# ============================================================================
# build.sh — build & run MIST-EP1 (RV32IMAC + RVV subset and custom SIMD).
#
#   ./build.sh [sim|rvfi|rvfi neg|clean]
#
#   sim / default   build & run scalar, vector, and RVV 1.0 smoke tests via Verilator
#   rvfi            run RVFI self-check (or negative control with 'neg')
#   clean           remove simulation and build artifacts
# ============================================================================
set -euo pipefail
cd "$(dirname "$0")"

ACTION="${1:-sim}"
PYTHON="${PYTHON:-$(command -v python3 || command -v python)}"
VERILATOR="${VERILATOR:-verilator}"
source rtl/files.sh

if [[ "$ACTION" == "clean" ]]; then
  rm -rf sim programs/build *.vcd obj_dir
  echo "Cleaned build and simulation artifacts."
  exit 0
fi

mkdir -p sim programs/build

# ---- RVFI Target -----------------------------------------------------------
if [[ "$ACTION" == "rvfi" ]]; then
  "$PYTHON" programs/build_smoke.py
  echo "== RVFI self-check =="
  $VERILATOR --binary --timing -j 2 -fno-life -Wno-fatal -Wno-lint -DRISCV_FORMAL -I$K --top-module tb_mist_ep1_rvfi --Mdir sim/rvfi_obj -o ../tb_mist_ep1_rvfi \
    $F rtl/mist_ep1_soc.sv tb/tb_mist_ep1_rvfi.sv > sim/rvfi_build.log 2>&1 || { tail -20 sim/rvfi_build.log; exit 1; }
  if [[ "${2:-}" == "neg" ]]; then
    echo "== NEGATIVE CONTROL (expect RVFI: FAIL) =="
    set +e
    out="$(./sim/tb_mist_ep1_rvfi +IMEM=programs/build/smoke.hex +NEG=1 2>&1)"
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
    out="$(./sim/tb_mist_ep1_rvfi +IMEM=programs/build/smoke.hex 2>&1)"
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

echo "Building MIST-EP1 simulation model with Verilator..."
$VERILATOR --binary --timing -j 2 -fno-life -Wno-fatal -Wno-lint -I$K --top-module tb_mist_ep1 --Mdir sim/obj -o ../Vtb_mist_ep1 \
  $F rtl/mist_ep1_soc.sv tb/tb_mist_ep1.sv > sim/verilator_build.log 2>&1 || { tail -20 sim/verilator_build.log; exit 1; }
SIM_RUNNER="./sim/Vtb_mist_ep1"

echo "== Scalar smoke =="
$SIM_RUNNER +IMEM=programs/build/smoke.hex | tee sim/smoke.log
if ! grep -q '^\[TB\] PASS' sim/smoke.log || grep -qE '^\[TB\] (FAIL|TIMEOUT)|^FATAL' sim/smoke.log; then
  echo "ERROR: scalar smoke failed"; exit 1
fi

echo "== Vector smoke (custom SIMD instructions) =="
$SIM_RUNNER +IMEM=programs/build/vsmoke.hex | tee sim/vsmoke.log
if ! grep -q '^\[TB\] PASS' sim/vsmoke.log || grep -qE '^\[TB\] (FAIL|TIMEOUT)|^FATAL' sim/vsmoke.log; then
  echo "ERROR: vector smoke failed"; exit 1
fi

echo "== RVV 1.0 subset directed test =="
$SIM_RUNNER +IMEM=programs/build/rvv.hex | tee sim/rvv.log
if ! grep -q '^\[TB\] PASS' sim/rvv.log || grep -qE '^\[TB\] (FAIL|TIMEOUT)|^FATAL' sim/rvv.log; then
  echo "ERROR: RVV subset test failed"; exit 1
fi
