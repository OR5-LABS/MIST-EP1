#!/usr/bin/env bash
# run_debug.sh — build & run the RISC-V Debug-Module testbench for MIST-EP1.
# Requires -DRISCV_DEBUG so the DM ports + halt/abstract/resume logic are present.
#   ./run_debug.sh          # main self-check (expect  DEBUG: PASS)
#   ./run_debug.sh neg      # negative control  (expect DEBUG: FAIL)
#
# The testbench ends with $finish and so exits 0 either way; this script reads
# the run's output and exits non-zero unless the expected verdict is present.
# In `neg` mode the expected verdict is DEBUG: FAIL — the deliberate negative
# control passes only when the check it breaks is actually caught.
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/three_sipp_esr/rtl
mkdir -p sim

echo "Compiling (RISCV_DEBUG)..."
"$IVL" -g2012 -DRISCV_DEBUG -I "$G" -I rtl -o sim/tb_mist_ep1_debug \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_regfile.sv" \
  "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_csr.sv" "$G/three_sipp_esr_rvc.sv" \
  "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_branch.sv" \
  rtl/mist_ep1_vregfile.sv rtl/mist_ep1_valu.sv rtl/mist_ep1_core.sv \
  tb/tb_mist_ep1_debug.sv

if [[ "${1:-}" == "neg" ]]; then
  echo "== NEGATIVE CONTROL (expect DEBUG: FAIL) =="
  want='^DEBUG: FAIL'; bad='^DEBUG: PASS'; label="debug negative control"
  args=(sim/tb_mist_ep1_debug +NEG=1)
else
  echo "== Debug-Module self-check (expect DEBUG: PASS) =="
  want='^DEBUG: PASS'; bad='^DEBUG: FAIL'; label="debug self-check"
  args=(sim/tb_mist_ep1_debug)
fi

set +e
out="$("$VVP" "${args[@]}" 2>&1)"; rc=$?
set -e
printf '%s\n' "$out"
if [ "$rc" -ne 0 ]; then
  echo "ERROR: $label: simulator exited $rc"; exit 1
fi
if ! printf '%s\n' "$out" | grep -qE "$want"; then
  echo "ERROR: $label: expected verdict /$want/ not found in the run output"; exit 1
fi
if printf '%s\n' "$out" | grep -qE "$bad"; then
  echo "ERROR: $label: the run reported a verdict matching /$bad/"; exit 1
fi
