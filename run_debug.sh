#!/usr/bin/env bash
# run_debug.sh — build & run the RISC-V Debug-Module testbench for Sharanga.
# Requires -DRISCV_DEBUG so the DM ports + halt/abstract/resume logic are present.
#   ./run_debug.sh          # main self-check (expect  DEBUG: PASS)
#   ./run_debug.sh neg      # negative control  (expect DEBUG: FAIL)
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
mkdir -p sim

echo "Compiling (RISCV_DEBUG)..."
"$IVL" -g2012 -DRISCV_DEBUG -I "$G" -I rtl -o sim/tb_sharanga_debug \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_csr.sv" "$G/gandiva_rvc.sv" \
  "$G/gandiva_immgen.sv" "$G/gandiva_branch.sv" \
  rtl/sharanga_vregfile.sv rtl/sharanga_valu.sv rtl/sharanga_core.sv \
  tb/tb_sharanga_debug.sv

if [[ "${1:-}" == "neg" ]]; then
  echo "== NEGATIVE CONTROL (expect DEBUG: FAIL) =="
  "$VVP" sim/tb_sharanga_debug +NEG=1
else
  echo "== Debug-Module self-check (expect DEBUG: PASS) =="
  "$VVP" sim/tb_sharanga_debug
fi
