#!/usr/bin/env python3
"""Directed RVV 1.0 subset test for MIST-EP1 (VLEN=128, SEW=32, LMUL=1 -> VLMAX=4).

Exercises the *real* RVV path (opcode OP-V 0x57 + vector load/store 0x07/0x27),
NOT the legacy packed-SIMD custom-0 path:

  vsetvli / vsetivli   -> vl = min(AVL, VLMAX)
  vle32.v / vse32.v    -> unit-stride element load/store
  vadd.vv, vmul.vv     -> lane-wise int32 arithmetic
  vmacc.vv             -> vd += vs1 * vs2
  vmv.v.x / vmv.x.s    -> scalar<->vector move

Expected values are computed here (the golden) and checked in-program by bne;
store 1 to tohost => PASS, 2 => FAIL. A NEGATIVE CONTROL (env NEG=1) corrupts one
expected element so the test must FAIL — proving the checks are load-bearing.

Also verifies vl handling: AVL=3 (< VLMAX) gives vl=3, and vadd over vl=3 leaves
the 4th destination element UNDISTURBED (tail-undisturbed).
"""
import os
from pathlib import Path

def u32(x): return x & 0xFFFFFFFF
def s32(x): return x-0x100000000 if x>=0x80000000 else x

def R(f7,rs2,rs1,f3,rd,op): return u32((f7<<25)|(rs2<<20)|(rs1<<15)|(f3<<12)|(rd<<7)|op)
def I(imm,rs1,f3,rd,op):    return u32(((imm&0xFFF)<<20)|(rs1<<15)|(f3<<12)|(rd<<7)|op)
def S(imm,rs2,rs1,f3,op):
    imm&=0xFFF
    return u32(((imm>>5)<<25)|(rs2<<20)|(rs1<<15)|(f3<<12)|((imm&0x1F)<<7)|op)
def B(imm,rs2,rs1,f3,op):
    imm&=0x1FFE
    return u32(((imm>>12&1)<<31)|((imm>>5&0x3F)<<25)|(rs2<<20)|(rs1<<15)|(f3<<12)|((imm>>1&0xF)<<8)|((imm>>11&1)<<7)|op)
def U(imm,rd,op): return u32((imm&0xFFFFF000)|(rd<<7)|op)

def addi(rd,rs1,i): return I(i,rs1,0,rd,0x13)
def lui(rd,i):      return U(i,rd,0x37)
def lw(rd,rs1,i):   return I(i,rs1,2,rd,0x03)
def sw(rs2,rs1,i):  return S(i,rs2,rs1,2,0x23)
def bne(rs1,rs2,i): return B(i,rs2,rs1,1,0x63)
def jal(rd,i):      return u32(((i&0x1FFFFE)>>20&1)<<31|((i>>1&0x3FF)<<21)|((i>>11&1)<<20)|((i>>12&0xFF)<<12)|(rd<<7)|0x6F)
def li(rd,v):
    v&=0xFFFFFFFF; lo=v&0xFFF
    hi=(v-(lo if lo<0x800 else lo-0x1000))&0xFFFFFFFF
    los=lo if lo<0x800 else lo-0x1000
    return [addi(rd,0,los)] if hi==0 else [lui(rd,hi),addi(rd,rd,los)]

# ---- RVV encodings -------------------------------------------------------
OPV=0x57; OPVL=0x07; OPVS=0x27
# vtype for SEW=32 (vsew=010), LMUL=1 (vlmul=000): zimm = 0b0_010_000 = 0x10
VTYPE_E32M1 = 0x10
# vtype for SEW=32 (vsew=010), LMUL=2 (vlmul=001): zimm = 0b0_010_001 = 0x11
VTYPE_E32M2 = 0x11
def vsetvli(rd,rs1,vtypei):     # AVL = x[rs1]
    return u32(((vtypei&0x7FF)<<20)|(rs1<<15)|(0b111<<12)|(rd<<7)|OPV)
def vsetivli(rd,uimm,vtypei):   # AVL = uimm[4:0]; instr[31:30]=11
    return u32((0b11<<30)|((vtypei&0x3FF)<<20)|((uimm&0x1F)<<15)|(0b111<<12)|(rd<<7)|OPV)
def vle32(vd,rs1):              # unit-stride load, vm=1, lumop=0, width=110
    return u32((0<<28)|(1<<25)|(0<<20)|(rs1<<15)|(0b110<<12)|(vd<<7)|OPVL)
def vse32(vs3,rs1):
    return u32((0<<28)|(1<<25)|(0<<20)|(rs1<<15)|(0b110<<12)|(vs3<<7)|OPVS)
def vadd_vv(vd,vs2,vs1,vm=1):  return u32((0b000000<<26)|(vm<<25)|(vs2<<20)|(vs1<<15)|(0b000<<12)|(vd<<7)|OPV)
def vmul_vv(vd,vs2,vs1,vm=1):  return u32((0b100101<<26)|(vm<<25)|(vs2<<20)|(vs1<<15)|(0b010<<12)|(vd<<7)|OPV)
def vmacc_vv(vd,vs1,vs2): return u32((0b101101<<26)|(1<<25)|(vs2<<20)|(vs1<<15)|(0b010<<12)|(vd<<7)|OPV)  # vd += vs1*vs2
def vmv_v_x(vd,rs1):      return u32((0b010111<<26)|(1<<25)|(0<<20)|(rs1<<15)|(0b100<<12)|(vd<<7)|OPV)
def vmv_x_s(rd,vs2):      return u32((0b010000<<26)|(1<<25)|(vs2<<20)|(0<<15)|(0b010<<12)|(rd<<7)|OPV)
# vmseq.vv (OPIVV f6=011000, vm=1): vd[i] = (vs1[i]==vs2[i]) ? 1 : 0 (mask into vd)
def vmseq_vv(vd,vs2,vs1):  return u32((0b011000<<26)|(1<<25)|(vs2<<20)|(vs1<<15)|(0b000<<12)|(vd<<7)|OPV)
# vmerge.vvm (OPIVV f6=010111, vm=0): vd[i] = v0[i] ? vs1[i] : vs2[i]
def vmerge_vvm(vd,vs2,vs1):return u32((0b010111<<26)|(0<<25)|(vs2<<20)|(vs1<<15)|(0b000<<12)|(vd<<7)|OPV)

TOHOST=0x20000000
A=0x80000000; Bv=0x80000010; C=0x80000020; D=0x80000030
# LMUL=2 (8-element) source/dest regions and a mask/merge scratch region.
E8=0x80000040; F8=0x80000060; G8=0x80000080   # 8 words each (0x20 bytes)
prog={}
def emit(a,*xs):
    for x in xs: prog[a]=x; a+=4
    return a

NEG = os.environ.get("NEG","0")=="1"

# ---- golden data (4 elements at SEW=32) ----------------------------------
va=[10, 20, 30, 40]
vb=[3,  5,  7,  9]
exp_add=[u32(va[i]+vb[i]) for i in range(4)]
exp_mul=[u32(va[i]*vb[i]) for i in range(4)]
# vmacc: acc starts as va (vd=v1), vd += vb * vc where vc=vb -> acc = va + vb*vb
vc=[2,4,6,8]
exp_macc=[u32(va[i]+vb[i]*vc[i]) for i in range(4)]
SPLAT=0x1234
exp_splat=SPLAT
# partial-vl (vl=3) vadd: only lanes 0..2 updated; lane3 keeps its prior value.
# We preload dest v10 with a known sentinel via vmv.v.x, then vadd over vl=3.
SENT=0x7777
exp_partial=[exp_add[0],exp_add[1],exp_add[2],SENT]  # lane3 undisturbed

# ---- LMUL=2 golden (8 elements, register pair) ----------------------------
e8=[100,200,300,400,500,600,700,800]     # -> v2:v3 (even/odd pair)
f8=[1,   2,  3,  4,  5,  6,  7,  8]       # -> v4:v5
exp_add8=[u32(e8[i]+f8[i]) for i in range(8)]

# ---- masking golden (vadd.vv under v0.t, masked-off lanes undisturbed) -----
# mask v0 = {1,0,1,0} over 4 lanes (element i active iff bit i set).
MASK4=[1,0,1,0]
MDEST=0xAAAA                             # sentinel preloaded into dest lanes
# masked vadd v13 = v1 + v2 under v0.t: active lanes take sum, inactive keep MDEST
exp_masked=[u32(va[i]+vb[i]) if MASK4[i] else MDEST for i in range(4)]

# ---- vmseq -> vmerge golden ------------------------------------------------
# p=[5,9,5,9] q=[5,0,0,9]; vmseq p==q -> mask {1,0,0,1} into v0.
# vmerge.vvm vd = v0 ? xvec : yvec, with xvec={11,22,33,44} yvec={55,66,77,88}.
p =[5,9,5,9]; q=[5,0,0,9]
mseq=[1 if p[i]==q[i] else 0 for i in range(4)]      # {1,0,0,1}
xvec=[11,22,33,44]; yvec=[55,66,77,88]
exp_merge=[xvec[i] if mseq[i] else yvec[i] for i in range(4)]

# NEGATIVE CONTROL: corrupt one expected value in EACH new-feature group so the
# LMUL=2 / masking / vmseq->vmerge checks are provably load-bearing (a silent
# bug in any new path would let the corrupted golden pass; corrupting the golden
# forces a FAIL, proving the check actually runs against real hardware output).
# NEGWHAT selects which group to corrupt: base(default)/lmul2/mask/merge.
if NEG:
    which = os.environ.get("NEGWHAT","base")
    if   which=="lmul2": exp_add8[5]=u32(exp_add8[5]^0xFF)   # LMUL=2 upper-group elem
    elif which=="mask":  exp_masked[2]=u32(exp_masked[2]^0xFF)# active masked lane
    elif which=="merge": exp_merge[0]=u32(exp_merge[0]^0xFF)  # vmseq->vmerge select
    else:                exp_add[2]=u32(exp_add[2]^0xFF)      # base vadd (original)

fixups=[]
def check(pc,reg,expected):
    for ins in li(31,expected): prog[pc]=ins; pc+=4
    fixups.append((pc,reg,31)); prog[pc]=bne(reg,31,0); pc+=4
    return pc

pc=0
# vector instructions are legal only with mstatus.VS != 0
pc=emit(pc,*li(1,0x600)); pc=emit(pc,I(0x300,1,2,0,0x73))   # csrs mstatus, x1
# --- write source vectors A, B, VC into DRAM ---
pc=emit(pc,*li(1,A))
for i,val in enumerate(va): pc=emit(pc,*li(2,val)); pc=emit(pc,sw(2,1,i*4))
pc=emit(pc,*li(1,Bv))
for i,val in enumerate(vb): pc=emit(pc,*li(2,val)); pc=emit(pc,sw(2,1,i*4))
pc=emit(pc,*li(1,D))
for i,val in enumerate(vc): pc=emit(pc,*li(2,val)); pc=emit(pc,sw(2,1,i*4))

# --- vsetvli x3, x0=... : AVL huge -> vl clamps to VLMAX=4; check x3==4 ---
pc=emit(pc,*li(4,100))                       # AVL=100
pc=emit(pc,vsetvli(3,4,VTYPE_E32M1))         # x3 = vl = min(100,4) = 4
pc=check(pc,3,4)

# --- vle32.v v1,(A) ; v2,(B) ; v4,(D) ---
pc=emit(pc,*li(1,A));  pc=emit(pc,vle32(1,1))
pc=emit(pc,*li(1,Bv)); pc=emit(pc,vle32(2,1))
pc=emit(pc,*li(1,D));  pc=emit(pc,vle32(4,1))

# --- vadd.vv v3 = v1 + v2 ; vse32 to C ; check each element ---
pc=emit(pc,vadd_vv(3,2,1))
pc=emit(pc,*li(1,C)); pc=emit(pc,vse32(3,1))
for i in range(4):
    pc=emit(pc,lw(5,1,i*4)); pc=check(pc,5,exp_add[i])

# --- vmul.vv v3 = v1 * v2 ; store ; check ---
pc=emit(pc,vmul_vv(3,2,1))
pc=emit(pc,*li(1,C)); pc=emit(pc,vse32(3,1))
for i in range(4):
    pc=emit(pc,lw(5,1,i*4)); pc=check(pc,5,exp_mul[i])

# --- vmacc.vv v1 += v2 * v4  (acc in v1 = va) ; store v1 ; check ---
pc=emit(pc,vmacc_vv(1,2,4))                   # v1 = v1 + v2*v4
pc=emit(pc,*li(1,C)); pc=emit(pc,vse32(1,1))
for i in range(4):
    pc=emit(pc,lw(5,1,i*4)); pc=check(pc,5,exp_macc[i])

# --- vmv.v.x v6, x7 (splat) ; vmv.x.s x8, v6 (lane0) ; check ---
pc=emit(pc,*li(7,SPLAT))
pc=emit(pc,vmv_v_x(6,7))
pc=emit(pc,vmv_x_s(8,6)); pc=check(pc,8,exp_splat)
# store splat vector and confirm every lane == SPLAT
pc=emit(pc,*li(1,C)); pc=emit(pc,vse32(6,1))
for i in range(4):
    pc=emit(pc,lw(5,1,i*4)); pc=check(pc,5,exp_splat)

# --- PARTIAL VL / tail-undisturbed -----------------------------------------
# preload v10 with sentinel via vmv.v.x, then vsetivli vl=3, vadd over vl=3.
pc=emit(pc,*li(7,SENT))
pc=emit(pc,vmv_v_x(10,7))                     # v10 = {SENT,SENT,SENT,SENT} (at vl=4)
# reload v1 (was clobbered by vmacc) with A
pc=emit(pc,*li(1,A)); pc=emit(pc,vle32(1,1))
pc=emit(pc,vsetivli(9,3,VTYPE_E32M1))         # x9 = vl = min(3,4) = 3
pc=check(pc,9,3)
pc=emit(pc,vadd_vv(10,2,1))                    # v10[0..2]=v1+v2 ; v10[3] UNDISTURBED
pc=emit(pc,*li(1,C)); pc=emit(pc,vse32(10,1))  # store 4 lanes (vse at vl=3 stores 3)
# vse at vl=3 only stores lanes 0..2; to read lane3 we set vl back to 4 then store.
pc=emit(pc,vsetivli(9,4,VTYPE_E32M1))          # vl=4
pc=emit(pc,*li(1,C)); pc=emit(pc,vse32(10,1))  # now store all 4 lanes
for i in range(4):
    pc=emit(pc,lw(5,1,i*4)); pc=check(pc,5,exp_partial[i])

# ===========================================================================
# LMUL=2 : vsetvli m2 clamps vl to VLMAX2=8; vadd spans register pairs.
# ===========================================================================
# write 8-element sources E8 (->v2:v3) and F8 (->v4:v5) into DRAM.
pc=emit(pc,*li(1,E8))
for i,val in enumerate(e8): pc=emit(pc,*li(2,val)); pc=emit(pc,sw(2,1,i*4))
pc=emit(pc,*li(1,F8))
for i,val in enumerate(f8): pc=emit(pc,*li(2,val)); pc=emit(pc,sw(2,1,i*4))
# vsetvli x11, x0=100, e32,m2 -> vl = min(100, 8) = 8  (check LMUL=2 length)
pc=emit(pc,*li(12,100))
pc=emit(pc,vsetvli(11,12,VTYPE_E32M2))
pc=check(pc,11,8)
# vle32.v v2,(E8) ; v4,(F8)   (each spans a register pair at LMUL=2)
pc=emit(pc,*li(1,E8)); pc=emit(pc,vle32(2,1))
pc=emit(pc,*li(1,F8)); pc=emit(pc,vle32(4,1))
# vadd.vv v6 = v2 + v4  (v6:v7 pair) ; store 8 elements ; check each
pc=emit(pc,vadd_vv(6,4,2))
pc=emit(pc,*li(1,G8)); pc=emit(pc,vse32(6,1))
for i in range(8):
    pc=emit(pc,lw(5,1,i*4)); pc=check(pc,5,exp_add8[i])

# ===========================================================================
# MASKING : vadd.vv under v0.t; masked-off lanes keep the old destination.
# ===========================================================================
pc=emit(pc,vsetivli(9,4,VTYPE_E32M1))          # back to e32,m1 vl=4
pc=check(pc,9,4)
# build v0 mask BIT-PACKED (RVV layout: element i -> bit i). {1,0,1,0} = 0b0101.
# We store the packed word into element 0 (lane 0) and zero the rest, then
# vle32 into v0 so v0[bit i] is the mask for element i.
MASK_PACKED=sum((MASK4[i]&1)<<i for i in range(4))   # 0b0101 = 0x5
pc=emit(pc,*li(1,C))
pc=emit(pc,*li(2,MASK_PACKED)); pc=emit(pc,sw(2,1,0))
pc=emit(pc,*li(2,0)); pc=emit(pc,sw(2,1,4)); pc=emit(pc,sw(2,1,8)); pc=emit(pc,sw(2,1,12))
pc=emit(pc,*li(1,C)); pc=emit(pc,vle32(0,1))    # v0[3:0] = 0b0101
# preload dest v13 with MDEST sentinel via vmv.v.x
pc=emit(pc,*li(7,MDEST)); pc=emit(pc,vmv_v_x(13,7))
# reload v1<-A, v2<-B (v2 was clobbered by the LMUL=2 section)
pc=emit(pc,*li(1,A));  pc=emit(pc,vle32(1,1))
pc=emit(pc,*li(1,Bv)); pc=emit(pc,vle32(2,1))
# masked vadd: v13 = v1 + v2 under v0.t (vm=0)
pc=emit(pc,vadd_vv(13,2,1,vm=0))
pc=emit(pc,*li(1,C)); pc=emit(pc,vse32(13,1))
for i in range(4):
    pc=emit(pc,lw(5,1,i*4)); pc=check(pc,5,exp_masked[i])

# ===========================================================================
# vmseq.vv -> v0, then vmerge.vvm selects by that mask.
# ===========================================================================
# load p (->v14), q (->v15)
pc=emit(pc,*li(1,C))
for i,val in enumerate(p): pc=emit(pc,*li(2,val)); pc=emit(pc,sw(2,1,i*4))
pc=emit(pc,*li(1,C)); pc=emit(pc,vle32(14,1))
pc=emit(pc,*li(1,C))
for i,val in enumerate(q): pc=emit(pc,*li(2,val)); pc=emit(pc,sw(2,1,i*4))
pc=emit(pc,*li(1,C)); pc=emit(pc,vle32(15,1))
# vmseq.vv v0 = (v14 == v15) -> mask {1,0,0,1}
pc=emit(pc,vmseq_vv(0,15,14))
# load xvec (->v16), yvec (->v17)
pc=emit(pc,*li(1,C))
for i,val in enumerate(xvec): pc=emit(pc,*li(2,val)); pc=emit(pc,sw(2,1,i*4))
pc=emit(pc,*li(1,C)); pc=emit(pc,vle32(16,1))
pc=emit(pc,*li(1,C))
for i,val in enumerate(yvec): pc=emit(pc,*li(2,val)); pc=emit(pc,sw(2,1,i*4))
pc=emit(pc,*li(1,C)); pc=emit(pc,vle32(17,1))
# vmerge.vvm v18 = v0 ? v16 : v17
pc=emit(pc,vmerge_vvm(18,17,16))
pc=emit(pc,*li(1,C)); pc=emit(pc,vse32(18,1))
for i in range(4):
    pc=emit(pc,lw(5,1,i*4)); pc=check(pc,5,exp_merge[i])

# --- success ---
pc=emit(pc,*li(7,TOHOST)); pc=emit(pc,addi(8,0,1)); pc=emit(pc,sw(8,7,0))
spin=pc; pc=emit(pc,jal(0,0))
FAIL=pc
pc=emit(pc,*li(7,TOHOST)); pc=emit(pc,addi(8,0,2)); pc=emit(pc,sw(8,7,0))
pc=emit(pc,jal(0,0))
for at,rs1,rs2 in fixups: prog[at]=bne(rs1,rs2,FAIL-at)

out=Path(__file__).parent/"build"; out.mkdir(exist_ok=True)
n=max(prog)//4+1
name="rvv_neg.hex" if NEG else "rvv.hex"
(out/name).write_text("\n".join(f"{prog.get(a*4,0x13):08x}" for a in range(n))+"\n")
print(f"Wrote {out/name} — {n} words. NEG={NEG}")
print(f"  exp_add={exp_add} exp_mul={exp_mul} exp_macc={exp_macc}")
print(f"  exp_partial(vl=3 tail-undisturbed)={exp_partial}")
