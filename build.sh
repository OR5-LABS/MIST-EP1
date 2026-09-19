#!/usr/bin/env bash
# Build & run Sharanga (RV32IM + packed-SIMD vector) under Icarus Verilog.
#   ./build.sh [sim|cosim|rvfi|rvfi neg|clean]
# Verifies the SCALAR core via golden co-simulation, then the VECTOR unit via a
# self-checking vector smoke (build-time golden values).
#
# Every simulation run is checked here, not just started: a testbench that ends
# with $finish exits 0 even when it printed FAIL, so this script inspects the
# run's output and exits non-zero unless the expected verdict is present. The
# `rvfi neg` deliberate negative control inverts that: it PASSES only when the
# testbench correctly reports RVFI: FAIL.
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
ACTION="${1:-sim}"
G=shared/gandiva/rtl

# run a simulation and require an expected verdict line in its output.
#   expect_verdict <label> <verdict regex> <forbidden regex> <vvp args...>
# Prints the run output, then returns non-zero (and the caller aborts under
# `set -e`) if vvp failed, the verdict is missing, or a forbidden line appears.
expect_verdict() {
  local label="$1" want="$2" bad="$3"; shift 3
  local out rc
  set +e
  out="$("$VVP" "$@" 2>&1)"; rc=$?
  set -e
  printf '%s\n' "$out"
  if [ "$rc" -ne 0 ]; then
    echo "ERROR: $label: simulator exited $rc"; return 1
  fi
  if ! printf '%s\n' "$out" | grep -qE "$want"; then
    echo "ERROR: $label: expected verdict /$want/ not found in the run output"; return 1
  fi
  if [ -n "$bad" ] && printf '%s\n' "$out" | grep -qE "$bad"; then
    echo "ERROR: $label: the run reported a failure line matching /$bad/"; return 1
  fi
  return 0
}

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
  if [[ "${2:-}" == "neg" ]]; then
    echo "== NEGATIVE CONTROL (expect RVFI: FAIL) =="
    # designed to fail: the control passes only if the checker catches it.
    expect_verdict "RVFI negative control" '^RVFI: FAIL' '^RVFI: PASS' \
      sim/tb_sharanga_rvfi +IMEM=programs/build/smoke.hex +NEG=1
  else
    expect_verdict "RVFI self-check" '^RVFI: PASS' '^RVFI: FAIL' \
      sim/tb_sharanga_rvfi +IMEM=programs/build/smoke.hex
  fi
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

# tb_sharanga prints "[TB] PASS" only on a tohost write of 1; "[TB] FAIL" or
# "[TB] TIMEOUT" otherwise. Both conditions are checked.
echo "== Scalar smoke =="
expect_verdict "scalar smoke" '^\[TB\] PASS' '^\[TB\] (FAIL|TIMEOUT)|^FATAL' \
  sim/tb_sharanga +IMEM=programs/build/smoke.hex
echo "== Vector smoke (legacy packed-SIMD) =="
expect_verdict "vector smoke" '^\[TB\] PASS' '^\[TB\] (FAIL|TIMEOUT)|^FATAL' \
  sim/tb_sharanga +IMEM=programs/build/vsmoke.hex
echo "== RVV 1.0 subset directed test =="
expect_verdict "RVV subset test" '^\[TB\] PASS' '^\[TB\] (FAIL|TIMEOUT)|^FATAL' \
  sim/tb_sharanga +IMEM=programs/build/rvv.hex

if [[ "$ACTION" == "cosim" ]]; then
  # cosim.py already exits non-zero on any retire-trace mismatch; `set -e`
  # propagates that.
  echo "== Scalar golden co-simulation =="
  VVP="$VVP" python shared/tools/cosim.py \
      --hex programs/build/smoke.hex --sim sim/tb_sharanga
fi
