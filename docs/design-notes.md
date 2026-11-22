# MIST-EP1 — vector / SIMD RV32IM core

The OR5 family's **vector / data-parallel class** — the archetype of the
IISc I2SRV32-V systolic-vector core and RVV-class machines. A multi-cycle
scalar core (no pipeline hazards) augmented with an 8 × 128-bit vector register
file and a 4-lane (4 × int32) packed-SIMD datapath.

## Vector ISA (custom-0 opcode `0x0B`, funct3-selected)

| funct3 | Mnemonic        | Operation |
|--------|-----------------|-----------|
| 0 | `VADD.VV vd,vs1,vs2`  | lane-wise vd[i] = vs1[i] + vs2[i] |
| 1 | `VSUB.VV vd,vs1,vs2`  | lane-wise subtract |
| 2 | `VMUL.VV vd,vs1,vs2`  | lane-wise 32-bit multiply (low) |
| 3 | `VXOR.VV vd,vs1,vs2`  | lane-wise xor |
| 4 | `VLOAD  vd,(rs1)`     | 128-bit load (4×32 burst) from scalar address |
| 5 | `VSTORE vs2,(rs1)`    | 128-bit store (4×32 burst) |
| 6 | `VDOT   rd,vs1,vs2`   | scalar = signed Σ vs1[i]·vs2[i] (reduction) |
| 7 | `VMV.X.S rd,vs1`      | scalar = lane 0 |

## Verification (two-pronged)

```bash
./build.sh cosim
```
1. **Scalar smoke + golden co-simulation** — the RV32IM scalar core is proven
   ISA-correct against `tools/golden_rv32im.py` (142 retires, byte-exact).
2. **Self-checking vector smoke** — `programs/build_vsmoke.py` loads two vectors,
   runs VADD/VMUL/VDOT/VMV, stores results back, and checks each lane against
   build-time-computed golden values (`add=[6,8,10,12]`, `mul=[5,12,21,32]`,
   `dot=70`). `tohost == 1` ⇒ the vector unit is correct.

This split mirrors how the family verifies accelerators: ISA co-simulation for
the scalar contract, build-time golden self-checking for custom datapath.

## Files

```
rtl/mist_ep1_vregfile.sv   8 x 128-bit vector register file
rtl/mist_ep1_valu.sv       4-lane SIMD ALU + dot-product reduction
rtl/mist_ep1_core.sv       multi-cycle scalar+vector FSM
rtl/mist_ep1_soc.sv        SoC wrapper
programs/build_vsmoke.py self-checking vector test generator
```

Reuses the verified scalar leaf cells from `shared/three_sipp_esr/rtl`.
