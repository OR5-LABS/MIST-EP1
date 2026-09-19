#!/usr/bin/env bash
# Build & run Sharanga (RV32IM + packed-SIMD vector) under Icarus Verilog.
#   ./build.sh [sim|cosim|clean]
# Verifies the SCALAR core via golden co-simulation, then the VECTOR unit via a
# self-checking vector smoke (build-time golden values).
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
ACTION="${1:-sim}"
G=shared/gandiva/rtl

if [[ "$ACTION" == "clean" ]]; then rm -rf sim programs/build *.vcd; echo Cleaned; exit 0; fi
mkdir -p sim programs/build
python programs/build_smoke.py

if [[ "$ACTION" == "rvfi" ]]; then
  echo "== RVFI self-check (single-channel; multi-cycle retire) =="
  "$IVL" -g2012 -DRISCV_FORMAL -I "$G" -I rtl -o sim/tb_sharanga_rvfi \
    "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
    "$G/gandiva_muldiv.sv" "$G/gandiva_csr.sv" "$G/gandiva_rvc.sv" \
    "$G/gandiva_immgen.sv" "$G/gandiva_branch.sv" \
    rtl/sharanga_vregfile.sv rtl/sharanga_valu.sv rtl/sharanga_core.sv rtl/sharanga_soc.sv \
    tb/tb_sharanga_rvfi.sv
  SNEG=""
  if [[ "${2:-}" == "neg" ]]; then SNEG="+NEG=1"; echo "== NEGATIVE CONTROL (expect RVFI: FAIL) =="; fi
  "$VVP" sim/tb_sharanga_rvfi +IMEM=programs/build/smoke.hex $SNEG
  exit 0
fi

python programs/build_vsmoke.py
python programs/build_rvv.py
echo "Compiling..."
"$IVL" -g2012 -I "$G" -I rtl -o sim/tb_sharanga \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_csr.sv" \
  "$G/gandiva_immgen.sv" "$G/gandiva_branch.sv" "$G/gandiva_rvc.sv" \
  rtl/sharanga_vregfile.sv rtl/sharanga_valu.sv rtl/sharanga_core.sv rtl/sharanga_soc.sv \
  tb/tb_sharanga.sv

echo "== Scalar smoke =="
"$VVP" sim/tb_sharanga +IMEM=programs/build/smoke.hex
echo "== Vector smoke (legacy packed-SIMD) =="
"$VVP" sim/tb_sharanga +IMEM=programs/build/vsmoke.hex
echo "== RVV 1.0 subset directed test =="
"$VVP" sim/tb_sharanga +IMEM=programs/build/rvv.hex

if [[ "$ACTION" == "cosim" ]]; then
  echo "== Scalar golden co-simulation =="
  VVP="$VVP" python shared/tools/cosim.py \
      --hex programs/build/smoke.hex --sim sim/tb_sharanga
fi
