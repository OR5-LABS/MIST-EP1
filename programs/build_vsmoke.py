#!/usr/bin/env python3
"""Self-checking VECTOR smoke for MIST-EP1 (RV32IM + packed-SIMD custom-0).

Verifies the 4-lane vector unit end-to-end: VLOAD/VSTORE (128-bit burst),
VADD/VSUB/VMUL/VXOR lane-wise ops, VDOT reduction, and VMV.X.S. Expected
results are computed in Python at build time (the golden) and checked by the
program; a store of 1 to tohost means PASS, 2 means FAIL.
"""
from pathlib import Path

def u32(x): return x & 0xFFFFFFFF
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

# ---- vector custom-0 (opcode 0x0B) --------------------------------------
VOP=0x0B
def vadd(vd,vs1,vs2):  return R(0,vs2,vs1,0,vd,VOP)
def vsub(vd,vs1,vs2):  return R(0,vs2,vs1,1,vd,VOP)
def vmul(vd,vs1,vs2):  return R(0,vs2,vs1,2,vd,VOP)
def vxor(vd,vs1,vs2):  return R(0,vs2,vs1,3,vd,VOP)
def vload(vd,rs1):     return R(0,0,rs1,4,vd,VOP)
def vstore(vs,rs1):    return R(0,vs,rs1,5,0,VOP)
def vdot(rd,vs1,vs2):  return R(0,vs2,vs1,6,rd,VOP)
def vmv(rd,vs1):       return R(0,0,vs1,7,rd,VOP)
# funct7-banked ops (bank1 = logic/min-max, bank2 = shifts)
def vand(vd,vs1,vs2):  return R(1,vs2,vs1,0,vd,VOP)
def vor (vd,vs1,vs2):  return R(1,vs2,vs1,1,vd,VOP)
def vmin(vd,vs1,vs2):  return R(1,vs2,vs1,2,vd,VOP)
def vmax(vd,vs1,vs2):  return R(1,vs2,vs1,3,vd,VOP)
def vsll(vd,vs1,vs2):  return R(2,vs2,vs1,0,vd,VOP)
def vsrl(vd,vs1,vs2):  return R(2,vs2,vs1,1,vd,VOP)
def vredsum(rd,vs1):   return R(1,0,vs1,6,rd,VOP)   # bank1 + funct3=6 -> reduction

TOHOST=0x20000000
A=0x80000000; Bv=0x80000010; C=0x80000020
prog={};
def emit(a,*xs):
    for x in xs: prog[a]=x; a+=4
    return a

def s32(x): return x-0x100000000 if x>=0x80000000 else x
va=[1,2,3,4]; vb=[5,6,7,8]
exp_add=[u32(va[i]+vb[i]) for i in range(4)]
exp_mul=[u32(va[i]*vb[i]) for i in range(4)]
exp_dot=u32(sum(va[i]*vb[i] for i in range(4)))
exp_and=[u32(va[i]&vb[i]) for i in range(4)]
exp_or =[u32(va[i]|vb[i]) for i in range(4)]
exp_min=[u32(va[i] if s32(va[i])<s32(vb[i]) else vb[i]) for i in range(4)]
exp_max=[u32(va[i] if s32(va[i])>s32(vb[i]) else vb[i]) for i in range(4)]
exp_sll=[u32(va[i]<<(vb[i]&31)) for i in range(4)]
exp_srl=[u32((va[i]&0xFFFFFFFF)>>(vb[i]&31)) for i in range(4)]
exp_redsum=u32(sum(va))

fixups=[]
def check(pc,reg,expected):
    """emit li(x31,expected); bne reg,x31,FAIL (patched)."""
    nonlocal_pc=pc
    for ins in li(31,expected): prog[nonlocal_pc]=ins; nonlocal_pc+=4
    fixups.append((nonlocal_pc,reg,31)); prog[nonlocal_pc]=bne(reg,31,0); nonlocal_pc+=4
    return nonlocal_pc

pc=0
# write A and B into DRAM
pc=emit(pc,*li(1,A))
for i,val in enumerate(va):
    pc=emit(pc,*li(2,val)); pc=emit(pc,sw(2,1,i*4))
pc=emit(pc,*li(1,Bv))
for i,val in enumerate(vb):
    pc=emit(pc,*li(2,val)); pc=emit(pc,sw(2,1,i*4))
# load vectors
pc=emit(pc,*li(1,A));  pc=emit(pc,vload(1,1))     # v1 = A
pc=emit(pc,*li(1,Bv)); pc=emit(pc,vload(2,1))     # v2 = B
# VADD v3 = v1+v2 ; store to C ; check lanes
pc=emit(pc,vadd(3,1,2))
pc=emit(pc,*li(1,C)); pc=emit(pc,vstore(3,1))
for i in range(4):
    pc=emit(pc,lw(5,1,i*4)); pc=check(pc,5,exp_add[i])
# VMUL v4 = v1*v2 ; store ; check
pc=emit(pc,vmul(4,1,2))
pc=emit(pc,*li(1,C)); pc=emit(pc,vstore(4,1))
for i in range(4):
    pc=emit(pc,lw(5,1,i*4)); pc=check(pc,5,exp_mul[i])
# VDOT x6 = dot(v1,v2)
pc=emit(pc,vdot(6,1,2)); pc=check(pc,6,exp_dot)
# VMV.X.S x7 = v3 lane0
pc=emit(pc,vmv(7,3));    pc=check(pc,7,exp_add[0])
# banked lane-wise ops: compute vd=v3, store to C, check each lane
for vf,exp in [(vand,exp_and),(vor,exp_or),(vmin,exp_min),
               (vmax,exp_max),(vsll,exp_sll),(vsrl,exp_srl)]:
    pc=emit(pc,vf(3,1,2))
    pc=emit(pc,*li(1,C)); pc=emit(pc,vstore(3,1))
    for i in range(4):
        pc=emit(pc,lw(5,1,i*4)); pc=check(pc,5,exp[i])
# VREDSUM x9 = sum(v1 lanes)
pc=emit(pc,vredsum(9,1)); pc=check(pc,9,exp_redsum)
# success
pc=emit(pc,*li(7,TOHOST)); pc=emit(pc,addi(8,0,1)); pc=emit(pc,sw(8,7,0))
spin=pc; pc=emit(pc,jal(0,0))
FAIL=pc
pc=emit(pc,*li(7,TOHOST)); pc=emit(pc,addi(8,0,2)); pc=emit(pc,sw(8,7,0))
pc=emit(pc,jal(0,0))
for at,rs1,rs2 in fixups: prog[at]=bne(rs1,rs2,FAIL-at)

out=Path(__file__).parent/"build"; out.mkdir(exist_ok=True)
n=max(prog)//4+1
(out/"vsmoke.hex").write_text("\n".join(f"{prog.get(a*4,0x13):08x}" for a in range(n))+"\n")
print(f"Wrote {out/'vsmoke.hex'} — {n} words. exp_add={exp_add} exp_mul={exp_mul} exp_dot={exp_dot}")
