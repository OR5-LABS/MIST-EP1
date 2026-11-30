#!/usr/bin/env bash
# ============================================================================
# build.sh — build & run MIST-EP1 (RV32IMAC + Vector/SIMD).
#
#   ./build.sh [sim|rvfi|rvfi neg|cosim|clean]
#
#   sim / default   build & run scalar, vector, and RVV 1.0 smoke tests via Verilator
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
G=shared/three_sipp_esr/rtl

if [[ "$ACTION" == "clean" ]]; then
  rm -rf sim programs/build *.vcd obj_dir
  echo "Cleaned build and simulation artifacts."
  exit 0
fi

mkdir -p sim programs/build

# ---- RVFI Target -----------------------------------------------------------
if [[ "$ACTION" == "rvfi" ]]; then
  "$PYTHON" programs/build_smoke.py
  echo "== RVFI self-check (single-channel; multi-cycle retire) =="
  "$IVL" -g2012 -DRISCV_FORMAL -I "$G" -I rtl -o sim/tb_mist_ep1_rvfi \
    "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_regfile.sv" \
    "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_csr.sv" "$G/three_sipp_esr_rvc.sv" \
    "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_branch.sv" \
    rtl/mist_ep1_vregfile.sv rtl/mist_ep1_valu.sv rtl/mist_ep1_core.sv rtl/mist_ep1_soc.sv \
    tb/tb_mist_ep1_rvfi.sv
  if [[ "${2:-}" == "neg" ]]; then
    echo "== NEGATIVE CONTROL (expect RVFI: FAIL) =="
    set +e
    out="$("$VVP" sim/tb_mist_ep1_rvfi +IMEM=programs/build/smoke.hex +NEG=1 2>&1)"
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
    out="$("$VVP" sim/tb_mist_ep1_rvfi +IMEM=programs/build/smoke.hex 2>&1)"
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
$VERILATOR --binary --timing -Wno-lint -Wno-UNOPTFLAT -Wno-fatal \
  -I"$G" -Irtl \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_regfile.sv" \
  "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_csr.sv" "$G/three_sipp_esr_rvc.sv" \
  "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_branch.sv" "$G/three_sipp_esr_decode.sv" \
  rtl/mist_ep1_vregfile.sv rtl/mist_ep1_valu.sv rtl/mist_ep1_core.sv rtl/mist_ep1_soc.sv \
  tb/tb_mist_ep1.sv --top-module tb_mist_ep1 -o "$(pwd)/sim/Vtb_mist_ep1" > sim/verilator_build.log 2>&1 || {
    echo "Verilator build failed, falling back to Icarus Verilog..."
    "$IVL" -g2012 -I "$G" -I rtl -o sim/tb_mist_ep1 \
      "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_regfile.sv" \
      "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_csr.sv" \
      "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_branch.sv" "$G/three_sipp_esr_rvc.sv" \
      rtl/mist_ep1_vregfile.sv rtl/mist_ep1_valu.sv rtl/mist_ep1_core.sv rtl/mist_ep1_soc.sv \
      tb/tb_mist_ep1.sv
}

SIM_RUNNER=""
if [[ -x sim/Vtb_mist_ep1 ]]; then
  SIM_RUNNER="./sim/Vtb_mist_ep1"
else
  SIM_RUNNER="$VVP sim/tb_mist_ep1"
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
      --hex programs/build/smoke.hex --sim sim/tb_mist_ep1
fi
