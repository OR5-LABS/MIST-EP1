#!/usr/bin/env bash
# run.sh <spike source> <spike build> <work dir> <first seed> <seeds> <instructions per seed>
# MIST-EP1 against Spike (linked as a library) with random programs, vector instructions included.
set -uo pipefail
S=$(realpath "$1") B=$(realpath "$2") W=$(mkdir -p "$3" && realpath "$3") a=$4 n=$5 N=$6; H=$(cd "$(dirname "$0")" && pwd); R=$(realpath "$H/../.."); export OBJCACHE=
G=$R/shared/three_sipp_esr/rtl; F=$G/three_sipp_esr_pkg.sv; for m in alu branch csr immgen muldiv regfile rvc; do F="$F $G/three_sipp_esr_$m.sv"; done
bash "$H/build.sh" "$S" "$B" "$W/ep1" "$H" "-fno-life -I$G -I$R/rtl $F $R/rtl/mist_ep1_vregfile.sv $R/rtl/mist_ep1_valu.sv $R/rtl/mist_ep1_core.sv" "-DSECURE=0" && "$W/ep1/sim" $a $n $N
