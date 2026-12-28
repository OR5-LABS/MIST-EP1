// ============================================================================
// mist_ep1_core.sv — RV32IMAC + packed-SIMD vector extension, multi-cycle.
//   'A' (atomics): LR.W/SC.W + all 9 AMO<op>.W via a MEM-stage read-modify-write
//     (S_AMO_LD reads M[rs1], S_AMO_ST writes back; a reservation reg gates SC.W).
//   'C' (compressed): 16-bit instructions expanded by the shared three_sipp_esr_rvc
//     decompressor in fetch; a 2-word fetch buffer (S_FETCH2) handles 32-bit
//     instructions that straddle a fetch-word boundary. PC steps by 2 or 4.
//
// MIST-EP1 is the OR5 family's vector / data-parallel class —
// the archetype of the IISc I2SRV32-V systolic-vector core and RVV machines.
// It is a multi-cycle scalar core (no pipeline hazards) with a 32 x 128-bit
// vector register file and a 4-lane (4 x int32) SIMD datapath.
//
// Custom-0 opcode (0x0B), funct3 selects the vector op:
//   0 VADD.VV   1 VSUB.VV   2 VMUL.VV   3 VXOR.VV     (vd = vs1 op vs2)
//   4 VLOAD  vd,(rs1)   5 VSTORE vs2,(rs1)            (128-bit, 4x32 burst)
//   6 VDOT   rd,vs1,vs2 (scalar = signed dot product)
//   7 VMV.X.S rd,vs1    (scalar = lane 0)
//
// funct7 selects a bank: see mist_ep1_valu.sv. A subset of RVV 1.0 is described below.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module mist_ep1_core
  import three_sipp_esr_pkg::*;
#(
  parameter logic [XLEN-1:0] RESET_PC = 32'h0000_0000
)(
  input  logic              clk,
  input  logic              rst,
  output logic [XLEN-1:0]   imem_addr,
  input  logic [XLEN-1:0]   imem_rdata,
  output logic [XLEN-1:0]   dmem_addr,
  output logic              dmem_re,
  output logic              dmem_we,
  output logic [3:0]        dmem_be,
  output logic [XLEN-1:0]   dmem_wdata,
  input  logic [XLEN-1:0]   dmem_rdata,
  output logic              retire_valid,
  output logic [XLEN-1:0]   retire_pc,
  output logic [XLEN-1:0]   retire_instr,
  output logic              retire_rd_we,
  output logic [4:0]        retire_rd,
  output logic [XLEN-1:0]   retire_rd_val
`ifdef RISCV_DEBUG
  ,
  // ---- debug port ----------------------------------------------------------
  // Halt, resume and register access on parallel signals. Gated behind RISCV_DEBUG so the
  // compliance/SoC build (which never defines it) is byte-for-byte unaffected.
  //   halt   : dbg_haltreq makes the core enter debug mode at the next fetch
  //            boundary — it saves PC->dpc, sets dcsr.cause, parks in S_HALTED.
  //   abstract GPR/CSR access : while halted, an Access-Register request
  //            (dbg_ar_valid) READS or WRITES any GPR (x1..x31) by stealing the
  //            regfile ports, or reads/writes dpc/dcsr; dbg_ar_done pulses done.
  //   resume : dbg_resumereq restores dpc->PC and execution continues, with any
  //            debug-written register value in effect.
  input  logic              dbg_haltreq,    // request entry to debug mode
  input  logic              dbg_resumereq,  // pulse: resume from debug
  output logic              dbg_halted,     // core is halted in debug mode
  input  logic              dbg_ar_valid,   // DM Access-Register request
  input  logic              dbg_ar_write,   // 1 = write, 0 = read
  input  logic              dbg_ar_csr,     // 1 = CSR access, 0 = GPR access
  input  logic [11:0]       dbg_ar_regno,   // GPR number (0-31) or CSR address
  input  logic [XLEN-1:0]   dbg_ar_wdata,
  output logic [XLEN-1:0]   dbg_ar_rdata,
  output logic              dbg_ar_done     // 1-cycle completion pulse
`endif
`ifdef RISCV_FORMAL
  ,
  // ---- RVFI retirement channel (single-retire; multi-cycle core) -----------
  output logic              rvfi_valid,
  output logic [63:0]       rvfi_order,
  output logic [31:0]       rvfi_insn,
  output logic              rvfi_trap,
  output logic              rvfi_halt,
  output logic              rvfi_intr,
  output logic [1:0]        rvfi_mode,
  output logic [1:0]        rvfi_ixl,
  output logic [4:0]        rvfi_rs1_addr,
  output logic [4:0]        rvfi_rs2_addr,
  output logic [XLEN-1:0]   rvfi_rs1_rdata,
  output logic [XLEN-1:0]   rvfi_rs2_rdata,
  output logic [4:0]        rvfi_rd_addr,
  output logic [XLEN-1:0]   rvfi_rd_wdata,
  output logic [XLEN-1:0]   rvfi_pc_rdata,
  output logic [XLEN-1:0]   rvfi_pc_wdata,
  output logic [XLEN-1:0]   rvfi_mem_addr,
  output logic [3:0]        rvfi_mem_rmask,
  output logic [3:0]        rvfi_mem_wmask,
  output logic [XLEN-1:0]   rvfi_mem_rdata,
  output logic [XLEN-1:0]   rvfi_mem_wdata
`endif
);
  localparam logic [6:0] OP_CUSTOM0 = 7'b0001011;
  typedef enum logic [3:0] { S_FETCH, S_EXEC, S_LOAD, S_MD, S_VLD, S_VST, S_LOAD2, S_STORE2,
                             S_RVLD, S_RVST, S_AMO_LD, S_AMO_ST, S_FETCH2, S_VARITH2, S_HALTED } state_e;
  state_e state;

  logic [XLEN-1:0] pc, instr;
  logic            instr_c;    // the current instruction was 16-bit compressed
  // ---- RVC (C extension) fetch buffer --------------------------------------
  // The core fetches a word from a word-aligned address; a compressed (16-bit)
  // instruction lives in the upper or lower halfword, and a 32-bit instruction
  // whose first halfword sits at pc[1]==1 STRADDLES two words (needs a 2nd read).
  // f_w0 latches the word containing pc; S_FETCH2 reads the following word for a
  // straddling 32-bit instruction and stitches {w1[15:0], f_w0[31:16]}.
  logic [31:0] f_w0;
  // imem address: word-aligned base of pc during S_FETCH/S_EXEC; the following
  // word during the straddle read S_FETCH2.
  assign imem_addr = (state==S_FETCH2) ? ({pc[XLEN-1:2],2'b00} + 32'd4)
                                       : {pc[XLEN-1:2],2'b00};
  // first halfword at pc (upper or lower half of the fetched word).
  wire [15:0] fetch_hw = pc[1] ? imem_rdata[31:16] : imem_rdata[15:0];
  wire        fetch_is_c = (fetch_hw[1:0] != 2'b11);         // compressed?
  wire        fetch_straddle = !fetch_is_c && pc[1];         // 32-bit crossing word
  // decompress the candidate halfword (only meaningful when fetch_is_c).
  wire [31:0] rvc_expanded; wire rvc_isc; wire rvc_ill;
  three_sipp_esr_rvc u_rvc (.instr16(fetch_hw), .instr32(rvc_expanded),
                     .is_compressed(rvc_isc), .decomp_illegal(rvc_ill));
  // 32-bit instruction assembled at pc when NOT compressed and NOT straddling
  // (both halves in this word: pc[1]==0 -> whole word).
  wire [31:0] fetch_w32 = imem_rdata;

  wire [6:0]  opcode = instr[6:0];
  wire [2:0]  funct3 = instr[14:12];
  wire [6:0]  funct7 = instr[31:25];
  wire [4:0]  rs1    = instr[19:15];
  wire [4:0]  rs2    = instr[24:20];
  wire [4:0]  rd     = instr[11:7];
  wire [4:0]  shamt_i   = instr[24:20];
  wire [11:0] sys_imm12 = instr[31:20];

  // ---- RV32 'A' (atomics) inline decode ------------------------------------
  // AMO opcode 0101111, funct3=010 (word). funct5 = instr[31:27] selects the op;
  // funct7[1]=aq / funct7[0]=rl are memory-ordering hints — no-ops on a single
  // hart, so they are ignored. Decoded here (inline, not touching the shared
  // scalar decode block) so the base decode stays identical to the family.
  wire        is_amo    = (opcode==7'b0101111) && (funct3==3'b010);
  wire [4:0]  amo_f5    = instr[31:27];
  wire        is_lr     = is_amo && (amo_f5==5'b00010);   // LR.W
  wire        is_sc     = is_amo && (amo_f5==5'b00011);   // SC.W
  wire        is_amo_rmw= is_amo && !is_lr && !is_sc;      // AMOADD/AND/OR/... .W
  // a recognised AMO funct5 (LR requires rs2==0). Anything else on this opcode
  // stays illegal (falls through to the base decoder's illegal=1).
  wire        amo_valid = is_amo &&
      ((amo_f5==5'b00010 && rs2==5'd0) ||                 // LR.W (rs2 must be 0)
       (amo_f5==5'b00011) || (amo_f5==5'b00001) ||        // SC / SWAP
       (amo_f5==5'b00000) || (amo_f5==5'b00100) ||        // ADD / XOR
       (amo_f5==5'b01100) || (amo_f5==5'b01000) ||        // AND / OR
       (amo_f5==5'b10000) || (amo_f5==5'b10100) ||        // MIN / MAX
       (amo_f5==5'b11000) || (amo_f5==5'b11100));         // MINU / MAXU
  // reservation set (single hart): valid + word address.
  logic            resv_valid;
  logic [XLEN-1:0] resv_addr;
  wire             sc_ok = resv_valid && (resv_addr == {rdata1[XLEN-1:2],2'b00});

  // immediate generator (shared leaf cell)
  logic [XLEN-1:0] imm_i, imm_s, imm_b, imm_u, imm_j, id_imm;
  three_sipp_esr_immgen u_imm (.instr(instr),
    .imm_i(imm_i), .imm_s(imm_s), .imm_b(imm_b), .imm_u(imm_u), .imm_j(imm_j));

  // ---- vector control ------------------------------------------------------
  wire is_vec  = (opcode == OP_CUSTOM0);
  wire [2:0] vop = funct3;
  wire vec_alu = is_vec && (vop <= 3'd3);
  wire vec_vld = is_vec && (vop == 3'd4);
  wire vec_vst = is_vec && (vop == 3'd5);
  wire vec_dot = is_vec && (vop == 3'd6);
  wire vec_mv  = is_vec && (vop == 3'd7);
  wire vec_scalar_wb = vec_dot | vec_mv;
  // funct7 selects a bank of operations: 0 all, 1 funct3 0-3 and 6, 2 funct3 0-3; the rest does not exist
  wire vec_exists = (funct7 == 7'd0) || (funct7 == 7'd1 && (vop <= 3'd3 || vop == 3'd6)) || (funct7 == 7'd2 && vop <= 3'd3);

  // ==========================================================================
  // RVV 1.0 subset — opcode OP-V (0x57), plus vector unit-stride load/store.
  // VLEN=128, SEW=32 only, LMUL 1 (VLMAX 4) or 2 (VLMAX 8, a pair {vreg, vreg+1} with an
  // even number, processed in two beats: see `lg` / S_VARITH2).
  //   vsetvli / vsetivli / vsetvl   any other vtype sets vill and vl = 0
  //   vle32.v / vse32.v    unit-stride, maskable
  //   vlse32.v / vsse32.v  strided, maskable; the stride must be a multiple of 4
  //   vadd.vv / vadd.vx / vsub.vv / vsub.vx / vminu.vv    maskable
  //   vmul.vv / vmul.vx / vmulhu.vv / vmulhu.vx / vmacc.vv / vnmsac.vx    maskable
  //   vmseq.vv             one bit per element, maskable
  //   vmerge.vvm / vmerge.vxm / vmv.v.v / vmv.v.x / vmv.x.s
  // Tail and masked-off elements are undisturbed, whatever vta and vma say.
  // Everything else in these opcodes is an illegal instruction, and so are these
  // instructions with vill = 1 or mstatus.VS = 0. vstart is always 0: no instruction
  // stops in the middle.
  // ==========================================================================
  localparam logic [6:0] OP_V     = 7'b1010111;  // OP-V (0x57)
  localparam logic [6:0] OP_VLOAD = 7'b0000111;  // vector loads (0x07)
  localparam logic [6:0] OP_VSTORE= 7'b0100111;  // vector stores (0x27)
  localparam int VLMAX1 = 4;                     // VLMAX at LMUL=1 (VLEN/SEW)
  localparam int VLMAX2 = 8;                     // VLMAX at LMUL=2 (register pair)

  wire [5:0] rvv_funct6 = instr[31:26];
  wire       rvv_vm     = instr[25];             // 1=unmasked, 0=masked (v0.t)
  // OP-V sub-formats via funct3: 000=OPIVV 010=OPMVV 100=OPIVX 110=OPMVX 111=OPCFG
  wire is_opv      = (opcode == OP_V);
  wire is_opcfg    = is_opv && (funct3 == 3'b111);          // vset{i}vli
  wire rvv_vsetivli= is_opcfg && (instr[31:30] == 2'b11);   // AVL = uimm[4:0]
  wire rvv_vsetvli = is_opcfg && (instr[31] == 1'b0);       // AVL = x[rs1]
  wire rvv_vsetvl  = is_opcfg && (funct7 == 7'b1000000);    // AVL = x[rs1], vtype = x[rs2]
  wire is_opivv    = is_opv && (funct3 == 3'b000);
  wire is_opmvv    = is_opv && (funct3 == 3'b010);
  wire is_opivx    = is_opv && (funct3 == 3'b100);
  wire is_opmvx    = is_opv && (funct3 == 3'b110);

  wire rvv_vadd  = is_opivv && (rvv_funct6 == 6'b000000);
  wire rvv_vmul  = is_opmvv && (rvv_funct6 == 6'b100101);
  wire rvv_vmulhu = is_opmvv && (rvv_funct6 == 6'b100100);    // high half, unsigned
  wire rvv_vmacc = is_opmvv && (rvv_funct6 == 6'b101101);
  wire rvv_vsub  = is_opivv && (rvv_funct6 == 6'b000010);     // vs2 - vs1
  wire rvv_vminu = is_opivv && (rvv_funct6 == 6'b000100);
  wire rvv_vaddx = is_opivx && (rvv_funct6 == 6'b000000);
  wire rvv_vsubx = is_opivx && (rvv_funct6 == 6'b000010);     // vs2 - x[rs1]
  wire rvv_vmulx = is_opmvx && (rvv_funct6 == 6'b100101);
  wire rvv_vmulhux = is_opmvx && (rvv_funct6 == 6'b100100);   // high half, unsigned
  wire rvv_vnmsacx = is_opmvx && (rvv_funct6 == 6'b101111);   // vd - x[rs1] * vs2
  // the first operand is x[rs1] in every element
  wire rvv_opx   = rvv_vaddx | rvv_vsubx | rvv_vmulx | rvv_vmulhux | rvv_vnmsacx;
  wire rvv_vmvvx = is_opivx && (rvv_funct6 == 6'b010111) && rvv_vm  && (rs2 == 5'd0);   // vmv.v.x (OPIVX)
  wire rvv_vmvvv = is_opivv && (rvv_funct6 == 6'b010111) && rvv_vm  && (rs2 == 5'd0);   // vmv.v.v
  wire rvv_vmergex = is_opivx && (rvv_funct6 == 6'b010111) && !rvv_vm;                   // vmerge.vxm
  wire rvv_vmvxs = is_opmvv && (rvv_funct6 == 6'b010000) && (rs1 == 5'd0) && rvv_vm; // vmv.x.s
  // vmseq.vv (OPIVV f6=011000): set-equal, writes a 1-bit-per-element mask to vd.
  wire rvv_vmseq = is_opivv && (rvv_funct6 == 6'b011000);
  // vmerge.vvm / vmv.v.v share OPIVV f6=010111: vm=0 -> vmerge (v0-select),
  //   vm=1 -> vmv.v.v (copy vs1). We implement the vm=0 merge form explicitly.
  wire rvv_vmerge= is_opivv && (rvv_funct6 == 6'b010111) && !rvv_vm;

  // arith ops that write a vreg through the lane datapath (subject to masking):
  wire rvv_arith   = rvv_vadd | rvv_vmul | rvv_vmacc | rvv_vmvvx
                     | rvv_vmseq | rvv_vmerge | rvv_vmergex | rvv_vmvvv
                     | rvv_vsub | rvv_vminu | rvv_vmulhu | rvv_opx;
  // nf = 0, mew = 0, mop = unit-stride with lumop = 0, or strided: no segment, indexed, whole-register or fault-only-first
  wire rvv_unit    = (funct3 == 3'b110) && (instr[31:26] == 6'd0) && (rs2 == 5'd0);
  wire rvv_strided = (funct3 == 3'b110) && (instr[31:26] == 6'b000010);   // x[rs2] = distance of the elements in bytes
  wire rvv_vle     = (opcode == OP_VLOAD)  && (rvv_unit || rvv_strided);   // vle32.v, vlse32.v
  wire rvv_vse     = (opcode == OP_VSTORE) && (rvv_unit || rvv_strided);   // vse32.v, vsse32.v
  wire is_rvv      = is_opv | rvv_vle | rvv_vse;

  // ---- vtype / vl CSR state ------------------------------------------------
  logic [31:0] vl_r;      // active vector length (elements)
  logic [2:0]  vcsr_r;    // {vxrm[1:0], vxsat}
  logic [31:0] vtype_r;   // packed vtype ({...,vlmul[2:0]} in low bits)
  // LMUL is encoded in vtype[2:0]: 000=m1, 001=m2; nothing else is supported.
  wire        vill      = vtype_r[31];
  wire        lmul2_r   = (vtype_r[2:0] == 3'b001);   // current op runs at LMUL=2?

  wire [31:0] rvv_avl   = rvv_vsetivli ? {27'd0, rs1} /* uimm in rs1 field */ : rdata1;
  wire [31:0] rvv_reqvt = rvv_vsetivli ? {22'd0, instr[29:20]} : rvv_vsetvl ? rdata2 : {21'd0, instr[30:20]};
  wire        rvv_keepvl  = !rvv_vsetivli && rs1 == 5'd0 && rd == 5'd0;
  wire        newvt_ok    = (rvv_reqvt[31:8] == 24'd0) && (rvv_reqvt[5:3] == 3'b010) && (rvv_reqvt[2:1] == 2'b00) &&   // e32, m1 or m2
                              !(rvv_keepvl && (vill || lmul2_r != rvv_reqvt[0]));                                        // keeping vl needs the same VLMAX
  wire [31:0] rvv_vtype   = newvt_ok ? rvv_reqvt : 32'h8000_0000;
  wire [31:0] rvv_vlmax   = rvv_reqvt[0] ? VLMAX2 : VLMAX1;
  // vl = min(AVL, VLMAX). rs1 = x0 (not for vsetivli): VLMAX, or with rd = x0 the old vl
  wire [31:0] rvv_want    = (rvv_vsetivli || rs1 != 5'd0) ? rvv_avl : (rd != 5'd0) ? 32'hFFFF_FFFF : vl_r;
  wire [31:0] rvv_newvl   = !newvt_ok ? 32'd0 : (rvv_want > rvv_vlmax) ? rvv_vlmax : rvv_want;

  // register groups: with LMUL = 2 the numbers are even; a masked instruction does not
  // write v0, except a mask; the mask that vmseq.vv writes may overlap a source group
  // in its first register only
  wire rvv_uses1  = rvv_vadd | rvv_vsub | rvv_vminu | rvv_vmul | rvv_vmulhu | rvv_vmacc | rvv_vmseq | rvv_vmerge | rvv_vmvvv;
  wire rvv_uses2  = rvv_vadd | rvv_vsub | rvv_vminu | rvv_vmul | rvv_vmulhu | rvv_vmacc | rvv_vmseq | rvv_vmerge | rvv_vmergex | rvv_opx;
  wire rvv_badreg = (lmul2_r && ((rvv_uses1 && rs1[0]) || (rvv_uses2 && rs2[0]) || ((rvv_arith || rvv_vle || rvv_vse) && !rvv_vmseq && rd[0]) ||
                                 (rvv_vmseq && (rd == rs1 + 5'd1 || rd == rs2 + 5'd1)))) ||
                    (!rvv_vm && (rvv_arith || rvv_vle) && !rvv_vmseq && rd == 5'd0);
  wire rvv_badstride = (rvv_vle || rvv_vse) && rvv_strided && rdata2[1:0] != 2'b00;   // elements would be misaligned
  wire vs_off;                                         // mstatus.VS = 0
  wire vec_illegal = (is_vec && !vec_exists) ||
                     ((is_opv || opcode == OP_VLOAD || opcode == OP_VSTORE) &&
                      (vs_off || !(rvv_vsetivli || rvv_vsetvli || rvv_vsetvl || ((rvv_arith || rvv_vmvxs || rvv_vle || rvv_vse) && !vill && !rvv_badreg && !rvv_badstride))));

  // ---- debug-mode state (RISC-V external debug) ----------------------------
  // Only meaningful under RISCV_DEBUG; when that macro is undefined these signals
  // fold to constants (dbg_mode=0, dbg_do=0) so every debug-conditioned path is
  // dead and the synthesized/compliance core is identical to before.
  logic            dbg_mode;        // 1 = halted in debug mode (S_HALTED)
  logic [XLEN-1:0] dpc;             // debug PC (CSR 0x7b1) — resume target
  logic [XLEN-1:0] dscratch0;       // CSR 0x7b2 (scratch)
  logic            dcsr_ebreakm;    // dcsr.ebreakm (0x7b0[15]) — ebreak->debug
  logic [2:0]      dcsr_cause;      // dcsr.cause (0x7b0[8:6]): 1=ebreak,3=haltreq
  logic            dbg_ar_busy;     // an Access-Register op is being serviced
`ifdef RISCV_DEBUG
  // dbg_sel: the abstract-access port-steal is active for the WHOLE duration the
  // DM holds dbg_ar_valid (while halted). The read mux (rf_ra1 / CSR addr /
  // dbg_ar_rdata) uses dbg_sel so the read data is combinationally valid across
  // the entire request window — the DM/TB can sample dbg_ar_rdata any time the
  // request is asserted (in particular when dbg_ar_done pulses).
  wire             dbg_sel    = dbg_mode && dbg_ar_valid;
  // dbg_do: the one-shot service edge — true only on the first cycle of a request
  // (before dbg_ar_busy latches). GPR/CSR WRITES commit exactly once on dbg_do so
  // a level-held request cannot double-write.
  wire             dbg_do     = dbg_sel && !dbg_ar_busy;
  wire             dbg_gpr_we = dbg_do && dbg_ar_write && !dbg_ar_csr;
  wire             dbg_haltreq_i   = dbg_haltreq;
  wire             dbg_resumereq_i = dbg_resumereq;
  assign           dbg_halted = (state == S_HALTED);
`else
  // no DM present: tie the whole debug apparatus off (dead logic).
  wire             dbg_sel         = 1'b0;
  wire             dbg_do          = 1'b0;
  wire             dbg_gpr_we      = 1'b0;
  wire             dbg_haltreq_i   = 1'b0;
  wire             dbg_resumereq_i = 1'b0;
`endif

  // ---- scalar register file ------------------------------------------------
  logic [XLEN-1:0] rdata1, rdata2, wb_value;
  logic            rf_we;
  // While halted, an abstract GPR access steals the regfile ports:
  //   read  -> ra1 = regno (rdata1 becomes the requested GPR)
  //   write -> we/wa/wd driven from the DM request (regno / wdata)
  // The dbg_ar_* ports only exist under RISCV_DEBUG; the mux inputs are picked
  // by macro so the non-debug build never references them (they fold to rs1/rd/
  // wb_value/rf_we exactly as the original core).
`ifdef RISCV_DEBUG
  wire [4:0]       rf_ra1 = (dbg_sel && !dbg_ar_csr) ? dbg_ar_regno[4:0] : rs1;
  wire [4:0]       rf_wa  = dbg_gpr_we ? dbg_ar_regno[4:0] : rd;
  wire [XLEN-1:0]  rf_wd  = dbg_gpr_we ? dbg_ar_wdata      : wb_value;
`else
  wire [4:0]       rf_ra1 = rs1;
  wire [4:0]       rf_wa  = rd;
  wire [XLEN-1:0]  rf_wd  = wb_value;
`endif
  wire             rf_we_eff = dbg_gpr_we | rf_we;
  three_sipp_esr_regfile #(.WRITE_FIRST(0)) u_rf (
    .clk(clk), .ra1(rf_ra1), .ra2(rs2), .rd1(rdata1), .rd2(rdata2),
    .we(rf_we_eff), .wa(rf_wa), .wd(rf_wd)
  );

  // ---- vector register file + ALU ------------------------------------------
  // The RVV path (below) reads/writes v0..v31 by full 5-bit index; the legacy
  // packed-SIMD path reads vs1=rs1/vs2=rs2 and writes vd=rd, any of v0..v31.
  logic [127:0] vd1, vd2, vd3, vd0, valu_y, vwd;
  logic [31:0]  valu_scalar;
  logic         vwe;
  logic [4:0]   vrf_ra1, vrf_ra2, vrf_ra3, vrf_wa;
  mist_ep1_vregfile u_vrf (
    .clk(clk), .va1(vrf_ra1), .va2(vrf_ra2), .va3(vrf_ra3),
    .vd1(vd1), .vd2(vd2), .vd3(vd3), .vd0(vd0),
    .vwe(vwe), .vwa(vrf_wa), .vwd(vwd)
  );
  // ---- LMUL=2 lane-group beat counter --------------------------------------
  // At LMUL=2 an arith/mask/merge op spans a register pair {vreg, vreg+1}. We
  // process it in two beats: lg=0 handles the even (low) reg / elements 0..3,
  // lg=1 handles the odd (high) reg / elements 4..7. At LMUL=1, lg stays 0 and
  // there is a single beat. The vreg index for the current beat is base + lg.
  logic lg;   // current lane-group beat (0 or 1)
  mist_ep1_valu u_valu (.vop(vop), .bank(funct7[1:0]), .a(vd1), .b(vd2),
                      .y(valu_y), .scalar_y(valu_scalar));

  // ---- vregfile address muxing (legacy packed-SIMD vs RVV) -----------------
  // Both the custom-0 path and RVV use full 5-bit indices:
  //   OPIVV/OPMVV: vs1=instr[19:15], vs2=instr[24:20]. In mist_ep1_valu the
  //   'a' operand is vd1 and 'b' is vd2; RVV computes elementwise on vs1,vs2 so
  //   we map vd1<-vs1 (rs1) and vd2<-vs2 (rs2) directly (already the wiring).
  // per-beat register index adds the lane-group offset. Arith uses the `lg`
  // register (walked 0->1 by S_VARITH2); memory uses the counter-derived group.
  wire       beat_lg = ((state==S_RVLD)||(state==S_RVST)) ? rvv_mem_lg : lg;
  wire [4:0] lg5 = {4'd0, beat_lg};
  always_comb begin
    if (rvv_vse) begin  // vse32.v: vs3 = rd (+lg), other ports unused
      vrf_ra1 = rd + lg5; vrf_ra2 = rd + lg5; vrf_ra3 = rd + lg5; vrf_wa = rd + lg5;
    end else if (rvv_vmseq) begin  // the mask is one register, also at LMUL=2
      vrf_ra1 = rs1 + lg5; vrf_ra2 = rs2 + lg5; vrf_ra3 = rd; vrf_wa = rd;
    end else if (is_rvv) begin  // RVV arith/load: vs1=rs1, vs2=rs2, vd=rd (all +lg)
      vrf_ra1 = rs1 + lg5; vrf_ra2 = rs2 + lg5; vrf_ra3 = rd + lg5; vrf_wa = rd + lg5;
    end else begin              // packed-SIMD, no lane-group
      vrf_ra1 = rs1; vrf_ra2 = rs2; vrf_ra3 = rd; vrf_wa = rd;
    end
  end

  // ---- RVV lane compute (SEW=32, 4 lanes) ----------------------------------
  // vd1 = v[vs1], vd2 = v[vs2], vd3 = v[vd] (accumulator for vmacc and vnmsac).
  wire [31:0] s1_0=vd1[31:0],  s1_1=vd1[63:32],  s1_2=vd1[95:64],  s1_3=vd1[127:96];
  wire [31:0] s2_0=vd2[31:0],  s2_1=vd2[63:32],  s2_2=vd2[95:64],  s2_3=vd2[127:96];
  wire [31:0] vd_0=vd3[31:0],  vd_1=vd3[63:32],  vd_2=vd3[95:64],  vd_3=vd3[127:96];

  // per-lane arithmetic result (before tail/mask handling). The op-select bits
  // and the splat scalar are passed as explicit arguments so the continuous-
  // assign sensitivity list covers a control change even when the data operands
  // are unchanged (iverilog only tracks a function's actual arguments).
  // One 32 x 32 multiplier per lane serves all multiplications: p is the full unsigned product.
  // sel: 0 vadd, 1 vmul, 2 vmacc, 3 vmv.v.x(splat), 4 vmseq(EQ), 5 vmerge, 8 vsub, 9 vminu, 10 vmulhu, 11 vnmsac
  function automatic [31:0] rvv_lane(input [3:0] sel, input [31:0] a,
                                     input [31:0] b, input [31:0] c, input [63:0] p,
                                     input [31:0] scl, input mbit);
    unique case (sel)
      4'd0: rvv_lane = a + b;           // vadd
      4'd1: rvv_lane = p[31:0];         // vmul
      4'd2: rvv_lane = c + p[31:0];     // vmacc.vv (vd += vs1*vs2)
      4'd3: rvv_lane = scl;             // vmv.v.x (splat x[rs1])
      4'd4: rvv_lane = (a == b) ? 32'd1 : 32'd0;   // vmseq.vv (per-elem compare)
      4'd6: rvv_lane = a;               // vmv.v.v
      4'd7: rvv_lane = mbit ? scl : b;  // vmerge.vxm: v0-bit ? x[rs1] : vs2
      4'd8: rvv_lane = b - a;           // vsub
      4'd9: rvv_lane = (b < a) ? b : a; // vminu.vv
      4'd10: rvv_lane = p[63:32];       // vmulhu
      4'd11: rvv_lane = c - p[31:0];    // vnmsac.vx (vd -= x[rs1]*vs2)
      default: rvv_lane = mbit ? a : b; // vmerge.vvm: v0-bit ? vs1 : vs2
    endcase
  endfunction
  wire [3:0] rvv_sel = (rvv_vmul | rvv_vmulx) ? 4'd1 : rvv_vmacc ? 4'd2 :
                       rvv_vmvvx  ? 4'd3 : rvv_vmseq  ? 4'd4 :
                       rvv_vmvvv  ? 4'd6 : rvv_vmergex ? 4'd7 :
                       rvv_vmerge ? 4'd5 : (rvv_vsub | rvv_vsubx) ? 4'd8 :
                       rvv_vminu  ? 4'd9 : (rvv_vmulhu | rvv_vmulhux) ? 4'd10 :
                       rvv_vnmsacx ? 4'd11 : 4'd0;
  wire [31:0] oa_0 = rvv_opx ? rdata1 : s1_0, oa_1 = rvv_opx ? rdata1 : s1_1,
              oa_2 = rvv_opx ? rdata1 : s1_2, oa_3 = rvv_opx ? rdata1 : s1_3;
  wire [63:0] mp_0 = {32'd0, oa_0} * {32'd0, s2_0}, mp_1 = {32'd0, oa_1} * {32'd0, s2_1},
              mp_2 = {32'd0, oa_2} * {32'd0, s2_2}, mp_3 = {32'd0, oa_3} * {32'd0, s2_3};
  // global element index base for this beat: 4*lg (lanes 4..7 at lg=1, LMUL=2).
  wire [3:0] eidx0 = {2'd0, lg, 2'b00};       // = 4*lg   (0 or 4)
  wire [3:0] ei0 = eidx0 + 4'd0, ei1 = eidx0 + 4'd1,
             ei2 = eidx0 + 4'd2, ei3 = eidx0 + 4'd3;
  // v0 mask bit per global element (1 bit/element in v0[i]); unmasked -> all 1.
  wire [7:0] v0mask = vd0[7:0];
  wire mb0 = rvv_vm ? 1'b1 : v0mask[ei0];
  wire mb1 = rvv_vm ? 1'b1 : v0mask[ei1];
  wire mb2 = rvv_vm ? 1'b1 : v0mask[ei2];
  wire mb3 = rvv_vm ? 1'b1 : v0mask[ei3];
  // vmerge always selects on the v0 bit (its "mask" is the select, not a predicate).
  wire sb0 = v0mask[ei0], sb1 = v0mask[ei1], sb2 = v0mask[ei2], sb3 = v0mask[ei3];
  wire [31:0] r0 = rvv_lane(rvv_sel, oa_0, s2_0, vd_0, mp_0, rdata1, sb0);
  wire [31:0] r1 = rvv_lane(rvv_sel, oa_1, s2_1, vd_1, mp_1, rdata1, sb1);
  wire [31:0] r2 = rvv_lane(rvv_sel, oa_2, s2_2, vd_2, mp_2, rdata1, sb2);
  wire [31:0] r3 = rvv_lane(rvv_sel, oa_3, s2_3, vd_3, mp_3, rdata1, sb3);

  // active(i): lane i is written iff its element index < vl AND (unmasked OR v0
  // bit set). The merges use v0 to select, so they write every element below vl.
  wire predicated = !(rvv_vmerge | rvv_vmergex);
  wire act0 = (ei0 < vl_r) && (!predicated || mb0);
  wire act1 = (ei1 < vl_r) && (!predicated || mb1);
  wire act2 = (ei2 < vl_r) && (!predicated || mb2);
  wire act3 = (ei3 < vl_r) && (!predicated || mb3);
  // tail/mask-undisturbed: inactive lane keeps its old destination element (vd3).
  wire [127:0] rvv_arith_dat = {
    act3 ? r3 : vd_3,
    act2 ? r2 : vd_2,
    act1 ? r1 : vd_1,
    act0 ? r0 : vd_0
  };
  // vmseq.vv writes one bit per element: element i -> bit i of vd. Bits of inactive and
  // tail elements, and all bits above, keep their value.
  wire [3:0] mseq_new = { s1_3==s2_3, s1_2==s2_2, s1_1==s2_1, s1_0==s2_0 }, mseq_act = { act3, act2, act1, act0 };
  wire [3:0] mseq_old = lg ? vd3[7:4] : vd3[3:0];
  wire [3:0] mseq_4   = (mseq_new & mseq_act) | (mseq_old & ~mseq_act);
  wire [127:0] rvv_mseq_y = lg ? {vd3[127:8], mseq_4, vd3[3:0]} : {vd3[127:4], mseq_4};
  // final vreg writeback datum for an arith/mask/merge op.
  wire [127:0] rvv_arith_y = rvv_vmseq ? rvv_mseq_y : rvv_arith_dat;
  // vmv.x.s : element 0 of vs2 -> GPR rd
  wire [31:0] rvv_vmvxs_val = s2_0;

  // ---- scalar decode (verbatim from verified Three-SIPP-ESR decoder + CUSTOM0) ----
  alu_op_e d_alu_op; br_op_e d_br_op; md_op_e d_md_op; wb_sel_e d_wb_sel;
  logic d_use_pc, d_use_imm, d_reg_we, d_mem_re, d_mem_we, d_mem_unsigned;
  logic [1:0] d_mem_width;
  logic d_is_branch, d_is_jal, d_is_jalr, d_is_md, d_is_csr;
  logic d_is_ecall, d_is_ebreak, d_is_mret, d_illegal, d_uses_rs2;

  always_comb begin
    d_alu_op=ALU_ADD; d_br_op=BR_NONE; d_md_op=MD_MUL; d_wb_sel=WB_ALU;
    d_use_pc=0; d_use_imm=1; d_reg_we=0; d_mem_re=0; d_mem_we=0;
    d_mem_width=2'd2; d_mem_unsigned=0; d_is_branch=0; d_is_jal=0; d_is_jalr=0;
    d_is_md=0; d_is_csr=0; d_is_ecall=0; d_is_ebreak=0; d_is_mret=0;
    d_illegal=0; d_uses_rs2=0; id_imm=imm_i;
    unique case (opcode)
      OP_LUI:   begin d_alu_op=ALU_PASS_B; id_imm=imm_u; d_reg_we=1; end
      OP_AUIPC: begin d_alu_op=ALU_ADD; d_use_pc=1; id_imm=imm_u; d_reg_we=1; end
      OP_JAL:   begin d_is_jal=1; d_wb_sel=WB_PC4; d_reg_we=1; id_imm=imm_j; end
      OP_JALR:  begin d_is_jalr=1; d_wb_sel=WB_PC4; d_reg_we=1; id_imm=imm_i;
                      if (funct3!=3'b000) d_illegal=1; end
      OP_BRANCH: begin
        d_is_branch=1; id_imm=imm_b; d_uses_rs2=1;
        unique case (funct3)
          3'b000:d_br_op=BR_EQ; 3'b001:d_br_op=BR_NE; 3'b100:d_br_op=BR_LT;
          3'b101:d_br_op=BR_GE; 3'b110:d_br_op=BR_LTU; 3'b111:d_br_op=BR_GEU;
          default:d_illegal=1;
        endcase
      end
      OP_LOAD: begin
        d_mem_re=1; d_reg_we=1; d_wb_sel=WB_MEM; id_imm=imm_i; d_alu_op=ALU_ADD;
        unique case (funct3)
          3'b000:begin d_mem_width=2'd0; d_mem_unsigned=0; end
          3'b001:begin d_mem_width=2'd1; d_mem_unsigned=0; end
          3'b010:begin d_mem_width=2'd2; d_mem_unsigned=0; end
          3'b100:begin d_mem_width=2'd0; d_mem_unsigned=1; end
          3'b101:begin d_mem_width=2'd1; d_mem_unsigned=1; end
          default:d_illegal=1;
        endcase
      end
      OP_STORE: begin
        d_mem_we=1; id_imm=imm_s; d_alu_op=ALU_ADD; d_uses_rs2=1;
        unique case (funct3)
          3'b000:d_mem_width=2'd0; 3'b001:d_mem_width=2'd1; 3'b010:d_mem_width=2'd2;
          default:d_illegal=1;
        endcase
      end
      OP_OPIMM: begin
        d_reg_we=1; id_imm=imm_i;
        unique case (funct3)
          3'b000:d_alu_op=ALU_ADD; 3'b010:d_alu_op=ALU_SLT; 3'b011:d_alu_op=ALU_SLTU;
          3'b100:d_alu_op=ALU_XOR; 3'b110:d_alu_op=ALU_OR;  3'b111:d_alu_op=ALU_AND;
          3'b001:begin d_alu_op=ALU_SLL; if(funct7!=0)d_illegal=1; id_imm={27'b0,shamt_i}; end
          3'b101:begin id_imm={27'b0,shamt_i};
                       if(funct7==7'b0000000)d_alu_op=ALU_SRL;
                       else if(funct7==7'b0100000)d_alu_op=ALU_SRA;
                       else d_illegal=1; end
          default:d_illegal=1;
        endcase
      end
      OP_OP: begin
        d_reg_we=1; d_use_imm=0; d_uses_rs2=1;
        if (funct7==7'b0000001) begin
          d_is_md=1; d_wb_sel=WB_MD;
          unique case (funct3)
            3'b000:d_md_op=MD_MUL; 3'b001:d_md_op=MD_MULH; 3'b010:d_md_op=MD_MULHSU;
            3'b011:d_md_op=MD_MULHU; 3'b100:d_md_op=MD_DIV; 3'b101:d_md_op=MD_DIVU;
            3'b110:d_md_op=MD_REM; 3'b111:d_md_op=MD_REMU; default:d_illegal=1;
          endcase
        end else begin
          unique case (funct3)
            3'b000:d_alu_op=alu_op_e'((funct7==7'b0100000)?ALU_SUB:ALU_ADD);
            3'b001:d_alu_op=ALU_SLL; 3'b010:d_alu_op=ALU_SLT; 3'b011:d_alu_op=ALU_SLTU;
            3'b100:d_alu_op=ALU_XOR;
            3'b101:d_alu_op=alu_op_e'((funct7==7'b0100000)?ALU_SRA:ALU_SRL);
            3'b110:d_alu_op=ALU_OR; 3'b111:d_alu_op=ALU_AND; default:d_illegal=1;
          endcase
          if (funct7!=7'b0000000 && !(funct7==7'b0100000 && (funct3==3'b000 || funct3==3'b101))) d_illegal=1;
        end
      end
      OP_SYSTEM: begin
        if (funct3==3'b000) begin
          unique case (sys_imm12)
            12'h000:d_is_ecall=1; 12'h001:d_is_ebreak=1; 12'h302:d_is_mret=1;
            12'h105: ;                             // WFI completes at once
            default:d_illegal=1;
          endcase
          if (rs1!=5'd0 || rd!=5'd0) begin d_is_ecall=0; d_is_ebreak=0; d_is_mret=0; d_illegal=1; end
        end else if (funct3==3'b100) d_illegal=1;
        else begin d_is_csr=1; d_reg_we=1; d_wb_sel=WB_CSR; end
      end
      OP_FENCE:  if (funct3[2:1]!=2'b00) d_illegal=1;   // FENCE, FENCE.I: memory accesses are already in order
      OP_CUSTOM0: ;   // legacy packed-SIMD ops handled by the vector datapath
      OP_V:       ;   // RVV OP-V (arith / config / vmv) handled by RVV datapath
      OP_VLOAD:   ;   // RVV vle32.v handled by RVV datapath
      OP_VSTORE:  ;   // RVV vse32.v handled by RVV datapath
      default: d_illegal=1;
    endcase
  end

  // ---- scalar datapath -----------------------------------------------------
  wire [XLEN-1:0] alu_a = d_use_pc  ? pc     : rdata1;
  wire [XLEN-1:0] alu_b = d_use_imm ? id_imm : rdata2;
  logic [XLEN-1:0] alu_y;
  three_sipp_esr_alu u_alu (.op(d_alu_op), .a(alu_a), .b(alu_b), .y(alu_y));

  logic br_taken;
  three_sipp_esr_branch u_br (.br_op(d_br_op), .a(rdata1), .b(rdata2), .taken(br_taken));

  wire ex_trap;
  logic md_busy, md_done; logic [XLEN-1:0] md_result;
  three_sipp_esr_muldiv u_md (
    .clk(clk), .rst(rst), .start(state==S_EXEC && d_is_md && !ex_trap),
    .op(d_md_op), .a(rdata1), .b(rdata2),
    .busy(md_busy), .done(md_done), .result(md_result)
  );

  wire  [1:0]      csr_fn = funct3[1:0];
  wire             csr_imm_mode = funct3[2];
  wire  [XLEN-1:0] csr_src = csr_imm_mode ? {27'b0, rs1} : rdata1;
  logic [XLEN-1:0] csr_rdata, csr_file, csr_wval;
  assign csr_rdata = (sys_imm12 == 12'hC20) ? vl_r : (sys_imm12 == 12'hC21) ? vtype_r : (sys_imm12 == 12'hC22) ? 32'd16 : (sys_imm12 == 12'h008) ? 32'd0 :
                     (sys_imm12 == 12'h009) ? {31'd0, vcsr_r[0]} : (sys_imm12 == 12'h00A) ? {30'd0, vcsr_r[2:1]} : (sys_imm12 == 12'h00F) ? {29'd0, vcsr_r} : csr_file;
  always_comb unique case (csr_fn)
    2'b01:  csr_wval = csr_src;
    2'b10:  csr_wval = csr_rdata |  csr_src;
    2'b11:  csr_wval = csr_rdata & ~csr_src;
    default: csr_wval = csr_rdata;
  endcase
  wire csr_do_write = d_is_csr && !((csr_fn != 2'b01) && (rs1==5'd0));

`ifdef RISCV_DEBUG
  // ---- debug abstract Access-Register read data ----------------------------
  // dcsr: xdebugver=4 (bits[31:28]), ebreakm(bit15), cause[8:6], prv=M(bits[1:0]).
  // dcsr fields: [31:28]=xdebugver(4), [15]=ebreakm, [8:6]=cause, [1:0]=prv(M=3)
  //   4 + 12 + 1 + 6 + 3 + 4 + 2 = 32 bits.
  wire [XLEN-1:0] dcsr_val = {4'd4, 12'd0, dcsr_ebreakm, 6'd0,
                              dcsr_cause, 4'd0, 2'b11};
  // GPR read uses the stolen ra1 (rdata1 == v[regno]); dpc/dcsr/dscratch0 local.
  assign dbg_ar_rdata = !dbg_ar_csr             ? rdata1    :
                        (dbg_ar_regno==12'h7b0) ? dcsr_val  :
                        (dbg_ar_regno==12'h7b1) ? dpc       :
                        (dbg_ar_regno==12'h7b2) ? dscratch0 :
                                                  csr_rdata;   // other CSRs
`endif

  // a valid AMO decodes to d_illegal (opcode not in the base case) but must NOT
  // trap; mask it out here so the base decode stays untouched for the family.
  // CSRs that exist; access to any other one, and a write to a read-only one, is illegal
  function automatic logic csr_exists(input logic [11:0] a);
    casez (a)      // first match wins
      12'h300, 12'h301, 12'h304, 12'h305, 12'h310, 12'h320,        // mstatus misa mie mtvec mstatush mcountinhibit
      12'h340, 12'h341, 12'h342, 12'h343, 12'h344,                 // mscratch mepc mcause mtval mip
      12'hB00, 12'hB02, 12'hB80, 12'hB82,                          // mcycle(h) minstret(h)
      12'hC00, 12'hC02, 12'hC80, 12'hC82,                          // cycle(h) instret(h)
      12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hF15: csr_exists = 1'b1;   // identification
      12'b1011_?00?_????, 12'b0011_001?_????: csr_exists = (a[4:0] >= 5'd3);   // mhpmcounter(h), mhpmevent 3..31: zero
      default: csr_exists = 1'b0;
    endcase
  endfunction
  // vxsat, vxrm and vcsr are plain storage: system software saves and clears them, but no instruction here uses them
  wire is_vcsrw  = (sys_imm12 == 12'h008) || (sys_imm12 == 12'h009) || (sys_imm12 == 12'h00A) || (sys_imm12 == 12'h00F);
  wire is_vcsr   = is_vcsrw || (sys_imm12 == 12'hC20) || (sys_imm12 == 12'hC21) || (sys_imm12 == 12'hC22);   // and vl vtype vlenb
  wire csr_fault = d_is_csr && (!(csr_exists(sys_imm12) || (is_vcsr && !vs_off)) || (csr_do_write && sys_imm12[11:10] == 2'b11));
  wire illegal_eff = (d_illegal && !amo_valid) || vec_illegal || csr_fault;
  // misaligned: atomics and vector accesses must be aligned (scalar loads and stores need not)
  wire mis_ld = ((is_lr && amo_valid) || vec_vld || (rvv_vle && vl_r != 0)) && rdata1[1:0] != 2'b00;
  wire mis_st = ((amo_valid && !is_lr) || vec_vst || (rvv_vse && vl_r != 0)) && rdata1[1:0] != 2'b00;
  // ebreak-into-debug: when dcsr.ebreakm is set an EBREAK in M-mode enters debug
  // mode (saves pc->dpc, cause=1) instead of taking a breakpoint trap. Only
  // meaningful under RISCV_DEBUG (dcsr_ebreakm folds to 0 otherwise), so the
  // non-debug core keeps the original EBREAK-traps-to-mtvec behaviour exactly.
  wire ebreak_to_debug = (state==S_EXEC) && d_is_ebreak && dcsr_ebreakm && !dbg_mode;
  // An EBREAK that enters debug must NOT also raise a breakpoint trap.
  assign ex_trap = (state==S_EXEC) &&
                 (illegal_eff | mis_ld | mis_st | d_is_ecall | (d_is_ebreak && !ebreak_to_debug));
  wire [3:0] ex_cause = illegal_eff ? CAUSE_ILLEGAL : mis_ld ? 4'd4 : mis_st ? 4'd6 :
                        d_is_ecall ? CAUSE_ECALL_M : CAUSE_BREAKPOINT;
  logic [XLEN-1:0] mtvec_w, mepc_w;

  // ---- vector load/store burst counter -------------------------------------
  // 3 bits so RVV LMUL=2 can iterate up to 8 elements. The legacy packed-SIMD
  // path uses only 0..3 (its last checks compare ==3, unchanged).
  logic [2:0]   vcnt;
  logic [127:0] vld_data;   // stages lanes of the CURRENT lane-group register
  wire vld_last = (vcnt == 3'd3);
  wire vst_last = (vcnt == 3'd3);
  wire [XLEN-1:0] vaddr = rdata1 + {27'd0, vcnt[1:0], 2'b00};

  // RVV load/store iterate over vl elements (SEW=32 -> word each). Element i lives at
  // rdata1 + i*4, or rdata1 + i*x[rs2]; rvv_eaddr steps through these addresses.
  // vcnt is the GLOBAL element index 0..vl-1.
  // Last beat when we've processed vl-1. (vl_r==0 handled in the FSM: no beats.)
  wire [2:0]      rvv_lastcnt = (vl_r == 0) ? 3'd0 : (vl_r[2:0] - 3'd1);
  wire            rvv_mem_last = (vcnt == rvv_lastcnt);
  logic [XLEN-1:0] rvv_eaddr;
  always_ff @(posedge clk)
    if (state==S_EXEC) rvv_eaddr <= rdata1;
    else               rvv_eaddr <= rvv_eaddr + (rvv_strided ? rdata2 : 32'd4);
  // lane-group (register within the pair) and within-group lane for the element.
  wire            rvv_mem_lg  = vcnt[2];         // 0 -> base reg, 1 -> base+1
  wire [1:0]      rvv_mem_ln  = vcnt[1:0];       // lane 0..3 inside that register
  // a register beat completes on its last lane (lane 3) or the final element.
  wire            rvv_grp_last = (rvv_mem_ln == 2'd3) || rvv_mem_last;

  // a scalar misaligned access crosses a word boundary (word off!=0, half off=3)
  wire mis = (d_mem_width==2'd2 && alu_y[1:0]!=2'b00) ||
             (d_mem_width==2'd1 && alu_y[1:0]==2'b11);
  // ---- AMO read-modify-write datapath --------------------------------------
  // AMO address = rs1 (rdata1), always word-aligned. S_AMO_LD reads M[rs1] into
  // amo_t; S_AMO_ST writes op(amo_t, rs2) and rd gets the original amo_t.
  logic [XLEN-1:0] amo_t;                 // captured original memory word (= rd)
  logic [XLEN-1:0] amo_res;               // op(amo_t, rs2) to store back
  always_comb begin
    unique case (amo_f5)
      5'b00001: amo_res = rdata2;                                          // SWAP
      5'b00000: amo_res = amo_t + rdata2;                                  // ADD
      5'b00100: amo_res = amo_t ^ rdata2;                                  // XOR
      5'b01100: amo_res = amo_t & rdata2;                                  // AND
      5'b01000: amo_res = amo_t | rdata2;                                  // OR
      5'b10000: amo_res = ($signed(amo_t) < $signed(rdata2)) ? amo_t : rdata2;  // MIN
      5'b10100: amo_res = ($signed(amo_t) > $signed(rdata2)) ? amo_t : rdata2;  // MAX
      5'b11000: amo_res = (amo_t < rdata2) ? amo_t : rdata2;              // MINU
      5'b11100: amo_res = (amo_t > rdata2) ? amo_t : rdata2;              // MAXU
      default:  amo_res = rdata2;
    endcase
  end
  // a memory-accessing AMO in S_EXEC starts the RMW: LR, any AMO<op>, or an SC
  // whose reservation is still valid. An SC that fails does NO memory access and
  // commits directly in S_EXEC (writing 1 to rd).
  wire amo_mem_ex = (state==S_EXEC) && amo_valid && !ex_trap &&
                    (is_lr || is_amo_rmw || (is_sc && sc_ok));

  // RVV memory ops leave S_EXEC into S_RVLD/S_RVST unless vl==0 (then commit now).
  wire rvv_mem_go = (rvv_vle | rvv_vse) && (vl_r != 0);
  wire rvv_mem_act = rvv_vm || vd0[vcnt];          // the element is active
  // An LMUL=2 arithmetic op needs a 2nd register beat (S_VARITH2) before it
  // retires; at LMUL=1 it commits directly in S_EXEC.
  wire rvv_arith_2beat = rvv_arith && lmul2_r;
  wire commit = (state==S_EXEC && ex_trap) || (state==S_EXEC && !d_mem_re && !d_is_md && !vec_vld && !vec_vst
                              && !rvv_mem_go && !(d_mem_we && mis) && !amo_mem_ex
                              && !rvv_arith_2beat && !ebreak_to_debug) ||
                (state==S_VARITH2) ||          // LMUL=2 arith 2nd beat retires here
                (state==S_LOAD && !mis) || (state==S_LOAD2) || (state==S_STORE2) ||
                (state==S_MD && md_done) ||
                (state==S_VLD && vld_last) || (state==S_VST && vst_last) ||
                (state==S_RVLD && rvv_mem_last) || (state==S_RVST && rvv_mem_last) ||
                (state==S_AMO_LD && is_lr) ||   // LR.W: load-only, commits after read
                (state==S_AMO_ST);              // AMO<op> / SC-success: write beat

  three_sipp_esr_csr #(.MISA_VAL((32'b01<<30)|(1<<0)|(1<<2)|(1<<8)|(1<<12)|(1<<23)), .MIE_MASK(32'd0), .VS(1'b1)) u_csr (  // RV32IMAC + X (packed-SIMD vector)
    .clk(clk), .rst(rst),
    .csr_addr(sys_imm12), .csr_rdata(csr_file),
    .csr_we(commit && csr_do_write && !ex_trap), .csr_wdata(csr_wval),
    .trap_set(commit && ex_trap), .trap_cause({1'b0, ex_cause}),
    .trap_epc(pc), .trap_tval(illegal_eff ? instr : (mis_ld | mis_st) ? rdata1 : d_is_ebreak ? pc : 32'b0),
    .mret(commit && d_is_mret && !ex_trap), .retire({1'b0, commit && !ex_trap}),
    .ev_branch(1'b0), .ev_brtaken(1'b0), .ev_load(1'b0), .ev_store(1'b0),
    .vs_dirty(vwe || (commit && is_opcfg && !ex_trap) || (commit && csr_do_write && !ex_trap && is_vcsrw)), .vs_off_o(vs_off),
    .priv_o(), .fetch_m_o(), .data_m_o(), .mmwp_o(), .mml_o(), .pmpcfg_o(), .pmpaddr_o(), .tw_o(),
    .trap_interrupt(1'b0), .irq_timer(1'b0), .irq_soft(1'b0), .irq_ext(1'b0),
    .irq_req(), .irq_cause(),
    .mtvec_o(mtvec_w), .mepc_o(mepc_w)
  );

  // ---- memory ports (scalar + vector muxed) --------------------------------
  // Scalar path uses a unified 8-byte shift window; a misaligned access takes a
  // 2nd beat (S_LOAD2/S_STORE2). Vector path (is_vmem) is word-aligned per lane.
  wire [1:0] ld_off = alu_y[1:0];
  wire is_vmem = (state==S_VLD) || (state==S_VST);
  wire is_store_ex = (state==S_EXEC) && d_mem_we && !ex_trap;
  logic [31:0] ld_w0;                     // first word captured for a misaligned load
  wire is_rvmem = (state==S_RVLD) || (state==S_RVST);
  wire [XLEN-1:0] sc_addr = (state==S_LOAD2 || state==S_STORE2)
                            ? ({alu_y[XLEN-1:2],2'b00} + 32'd4) : {alu_y[XLEN-1:2],2'b00};
  wire is_amo_mem = (state==S_AMO_LD) || (state==S_AMO_ST);
  assign dmem_addr = is_amo_mem ? {rdata1[XLEN-1:2],2'b00} :
                     is_rvmem ? {rvv_eaddr[XLEN-1:2],2'b00} :
                     is_vmem  ? {vaddr[XLEN-1:2],2'b00} : sc_addr;
  assign dmem_re   = (state==S_LOAD) || (state==S_LOAD2) || (state==S_VLD) || (state==S_RVLD && rvv_mem_act)
                     || (state==S_AMO_LD);
  assign dmem_we   = is_store_ex || (state==S_STORE2) || (state==S_VST) || (state==S_RVST && rvv_mem_act)
                     || (state==S_AMO_ST);
  // AMO<op> stores op(amo_t,rs2); SC.W stores rs2. Always the full aligned word.
  wire [31:0] amo_wdata = is_sc ? rdata2 : amo_res;

  // RVV store: current element (within-group lane rvv_mem_ln) of v[vs3+lg]
  // (routed to vd1 during S_RVST; the lane-group register is selected by beat_lg).
  wire [31:0] rvv_st_word = (rvv_mem_ln==2'd0)?vd1[31:0]:(rvv_mem_ln==2'd1)?vd1[63:32]:
                            (rvv_mem_ln==2'd2)?vd1[95:64]:vd1[127:96];
  wire [31:0] vst_word = (vcnt==2'd0)?vd2[31:0]:(vcnt==2'd1)?vd2[63:32]:
                         (vcnt==2'd2)?vd2[95:64]:vd2[127:96];
  // scalar store: value placed in an 8-byte window at the byte offset
  wire [31:0] st_val = (d_mem_width==2'd0) ? {24'b0, rdata2[7:0]} :
                       (d_mem_width==2'd1) ? {16'b0, rdata2[15:0]} : rdata2;
  wire [63:0] st_sh  = {32'b0, st_val} << {ld_off, 3'b000};
  wire [7:0]  be8    = (((d_mem_width==2'd0)?8'h01:(d_mem_width==2'd1)?8'h03:8'h0F)) << ld_off;
  assign dmem_be    = (is_vmem || state==S_RVST || state==S_AMO_ST) ? 4'b1111 :
                      (state==S_STORE2) ? be8[7:4] :
                      is_store_ex ? be8[3:0] : 4'b0000;
  assign dmem_wdata = (state==S_AMO_ST) ? amo_wdata :
                      (state==S_RVST) ? rvv_st_word :
                      (state==S_VST) ? vst_word :
                      (state==S_STORE2) ? st_sh[63:32] : st_sh[31:0];

  // scalar load assembly: {word1,word0} >> off*8, then width-extract
  wire [63:0] ld_comb = (state==S_LOAD2) ? {dmem_rdata, ld_w0} : {32'b0, dmem_rdata};
  wire [63:0] ld_sh   = ld_comb >> {ld_off, 3'b000};
  wire [7:0]  dr_b = ld_sh[7:0];
  wire [15:0] dr_h = ld_sh[15:0];
  wire [XLEN-1:0] load_data =
      (d_mem_width==2'd0) ? (d_mem_unsigned ? {24'b0,dr_b} : {{24{dr_b[7]}},dr_b}) :
      (d_mem_width==2'd1) ? (d_mem_unsigned ? {16'b0,dr_h} : {{16{dr_h[15]}},dr_h}) :
      ld_sh[31:0];

  // ---- vector writeback ----------------------------------------------------
  wire [127:0] vld_full = {dmem_rdata, vld_data[95:0]};

  // RVV load assembly (per lane-group register): within-group lanes below the
  // current one are staged in vld_data; the current lane (rvv_mem_ln) is
  // dmem_rdata. Lanes are keyed off the GLOBAL element index (4*lg + lane) for
  // the vl tail check: lane i keeps old v[rd+lg] (=vd3) when its global index
  // >= vl (partial final group / tail-undisturbed).
  wire [3:0] ld_e0 = {2'd0, rvv_mem_lg, 2'b00} + 4'd0;
  wire [3:0] ld_e1 = {2'd0, rvv_mem_lg, 2'b00} + 4'd1;
  wire [3:0] ld_e2 = {2'd0, rvv_mem_lg, 2'b00} + 4'd2;
  wire [3:0] ld_e3 = {2'd0, rvv_mem_lg, 2'b00} + 4'd3;
  wire [31:0] rvv_le0 = (rvv_mem_ln==2'd0) ? dmem_rdata : vld_data[31:0];
  wire [31:0] rvv_le1 = (rvv_mem_ln==2'd1) ? dmem_rdata : vld_data[63:32];
  wire [31:0] rvv_le2 = (rvv_mem_ln==2'd2) ? dmem_rdata : vld_data[95:64];
  wire [31:0] rvv_le3 = (rvv_mem_ln==2'd3) ? dmem_rdata : vld_data[127:96];
  wire [127:0] rvv_ld_y = {
    (ld_e3 < vl_r && (rvv_vm || vd0[ld_e3[2:0]])) ? rvv_le3 : vd_3,
    (ld_e2 < vl_r && (rvv_vm || vd0[ld_e2[2:0]])) ? rvv_le2 : vd_2,
    (ld_e1 < vl_r && (rvv_vm || vd0[ld_e1[2:0]])) ? rvv_le1 : vd_1,
    (ld_e0 < vl_r && (rvv_vm || vd0[ld_e0[2:0]])) ? rvv_le0 : vd_0
  };

  assign vwd = ((state==S_RVLD)||(state==S_VARITH2)) ? ((state==S_RVLD) ? rvv_ld_y : rvv_arith_y) :
               (state==S_EXEC && rvv_arith) ? rvv_arith_y :
               (state==S_VLD)           ? vld_full : valu_y;
  // RVV load writes the destination register at every lane-group completion
  // (rvv_grp_last) so LMUL=2 commits both registers of the pair. Arith writes
  // in S_EXEC (beat lg=0, whether or not it also commits) and, for LMUL=2,
  // again in S_VARITH2 (beat lg=1). ex_trap suppresses the write.
  assign vwe = (commit && vec_alu && !ex_trap) || (state==S_VLD && vld_last) ||
               (state==S_EXEC && rvv_arith && !ex_trap) ||
               (state==S_VARITH2) ||
               (state==S_RVLD && rvv_grp_last);

  // ---- scalar writeback value ----------------------------------------------
  always_comb begin
    if (state==S_AMO_LD)    wb_value = dmem_rdata;  // LR.W -> loaded word
    else if (state==S_AMO_ST) wb_value = is_sc ? 32'd0 : amo_t; // SC ok -> 0, AMO -> orig
    else if (state==S_EXEC && is_sc) wb_value = 32'd1; // SC fail -> 1
    else if (is_opcfg)      wb_value = rvv_newvl;   // vset{i}vli -> new vl into rd
    else if (rvv_vmvxs)     wb_value = rvv_vmvxs_val; // vmv.x.s -> element0 into rd
    else if (vec_scalar_wb) wb_value = valu_scalar;
    else if (state==S_LOAD || state==S_LOAD2) wb_value = load_data;
    else if (state==S_MD)   wb_value = md_result;
    else unique case (d_wb_sel)
      WB_PC4 : wb_value = pc + ilen;     // link addr = pc + (2 if compressed else 4)
      WB_CSR : wb_value = csr_rdata;
      WB_MD  : wb_value = md_result;
      default: wb_value = alu_y;
    endcase
  end
  // vsetvli/vsetivli always write rd (even x0 target uses special AVL semantics
  // we don't need here); vmv.x.s writes rd. RVV arith/mem write vregs, not GPRs.
  wire rvv_gpr_wb = is_opcfg | rvv_vmvxs;
  // AMO/LR/SC all write rd (SC writes 0/1, LR the loaded word, AMO the original).
  assign rf_we = commit && !ex_trap && (rd != 5'd0) &&
                 ((d_reg_we && !is_vec && !is_rvv) || vec_scalar_wb || rvv_gpr_wb
                  || amo_valid);

  // ---- next PC -------------------------------------------------------------
  // instruction length: 2 bytes if the fetched instruction was compressed.
  wire [XLEN-1:0] ilen = instr_c ? 32'd2 : 32'd4;
  wire [XLEN-1:0] jalr_t = (rdata1 + id_imm) & ~32'd1;
  logic [XLEN-1:0] next_pc;
  always_comb begin
    next_pc = pc + ilen;
    if (commit) begin
      if      (ex_trap)                 next_pc = mtvec_w;
      else if (d_is_mret)               next_pc = mepc_w;
      else if (d_is_jal)                next_pc = pc + id_imm;
      else if (d_is_jalr)               next_pc = jalr_t;
      else if (d_is_branch && br_taken) next_pc = pc + id_imm;
    end
  end

  // ---- FSM -----------------------------------------------------------------
  always_ff @(posedge clk) begin
    if (rst) begin
      state <= S_FETCH; pc <= RESET_PC; instr <= 32'h0000_0013; vcnt <= 3'd0;
      vl_r <= 32'd0; vtype_r <= 32'h8000_0000; vcsr_r <= 3'd0; lg <= 1'b0;
      resv_valid <= 1'b0; resv_addr <= '0; amo_t <= '0;
      instr_c <= 1'b0; f_w0 <= 32'h0;
      dbg_mode <= 1'b0; dpc <= '0; dscratch0 <= '0;
      dcsr_ebreakm <= 1'b0; dcsr_cause <= 3'd0; dbg_ar_busy <= 1'b0;
`ifdef RISCV_DEBUG
      dbg_ar_done <= 1'b0;
`endif
    end else begin
`ifdef RISCV_DEBUG
      // ---- debug Access-Register servicing (while halted) ------------------
      // A GPR read/write is handled by the stolen regfile ports (combinational
      // for read; the write commits on this clock via rf_we_eff). CSR writes to
      // the debug-local CSRs (dpc/dcsr/dscratch0) land here. dbg_ar_done pulses
      // for exactly one cycle so the DM/TB can latch the result.
      dbg_ar_done <= 1'b0;
      if (dbg_do) begin
        dbg_ar_busy <= 1'b1;
        dbg_ar_done <= 1'b1;
        if (dbg_ar_write && dbg_ar_csr) unique case (dbg_ar_regno)
          12'h7b0: dcsr_ebreakm <= dbg_ar_wdata[15];
          12'h7b1: dpc          <= {dbg_ar_wdata[XLEN-1:1], 1'b0};
          12'h7b2: dscratch0    <= dbg_ar_wdata;
          default: ;
        endcase
      end
      if (!dbg_ar_valid) dbg_ar_busy <= 1'b0;
`endif
      if (commit && csr_do_write && !ex_trap) begin
        if (sys_imm12 == 12'h009) vcsr_r[0]   <= csr_wval[0];
        if (sys_imm12 == 12'h00A) vcsr_r[2:1] <= csr_wval[1:0];
        if (sys_imm12 == 12'h00F) vcsr_r      <= csr_wval[2:0];
      end
      // vtype/vl update on vsetvli/vsetivli commit (single-cycle in S_EXEC)
      if (state==S_EXEC && is_opcfg && !ex_trap) begin
        vl_r    <= rvv_newvl;
        vtype_r <= rvv_vtype;
      end
      unique case (state)
        S_FETCH: begin
          f_w0 <= imem_rdata;               // hold word0 for a possible straddle
          if (dbg_haltreq_i && !dbg_mode) begin  // external halt at fetch boundary
            dpc <= pc; dcsr_cause <= 3'd3; dbg_mode <= 1'b1; state <= S_HALTED;
          end else if (fetch_is_c) begin    // 16-bit compressed -> expand now
            instr <= rvc_expanded; instr_c <= 1'b1; state <= S_EXEC;
          end else if (fetch_straddle) begin // 32-bit crossing the word boundary
            instr_c <= 1'b0; state <= S_FETCH2;
          end else begin                     // 32-bit fully inside this word
            instr <= fetch_w32; instr_c <= 1'b0; state <= S_EXEC;
          end
        end
        S_FETCH2: begin                      // read word1; stitch the 32-bit instr
          instr <= {imem_rdata[15:0], f_w0[31:16]}; state <= S_EXEC;
        end
        S_EXEC: begin
`ifdef RISCV_DEBUG
          // EBREAK with dcsr.ebreakm enters debug mode instead of trapping: the
          // ebreak does not retire (commit gated), pc->dpc, cause=1, park.
          if (ebreak_to_debug) begin
            dpc <= pc; dcsr_cause <= 3'd1; dbg_mode <= 1'b1; state <= S_HALTED;
          end else
`endif
          // ---- RV32 'A' atomics (word-aligned; illegal case falls through) ----
          if      (amo_mem_ex)                  state <= S_AMO_LD;  // LR / AMO / SC-ok
          else if (amo_valid && is_sc && !sc_ok && !ex_trap) begin  // SC failed
            resv_valid <= 1'b0;                 // any SC clears the reservation
            pc <= next_pc; state <= S_FETCH;    // rd=1, no store (commits here)
          end
          else if (d_mem_re && !ex_trap)        state <= S_LOAD;
          else if (d_is_md  && !ex_trap)        state <= S_MD;
          else if (vec_vld && !ex_trap)         begin state <= S_VLD; vcnt <= 2'd0; end
          else if (vec_vst && !ex_trap)         begin state <= S_VST; vcnt <= 2'd0; end
          else if (rvv_vle && rvv_mem_go && !ex_trap) begin state <= S_RVLD; vcnt <= 3'd0; end
          else if (rvv_vse && rvv_mem_go && !ex_trap) begin state <= S_RVST; vcnt <= 3'd0; end
          else if (rvv_arith_2beat && !ex_trap) begin
            // LMUL=2 arith: beat lg=0 wrote v[rd] this cycle; advance to beat 1.
            lg <= 1'b1; state <= S_VARITH2;
          end
          else if (d_mem_we && !ex_trap && mis) state <= S_STORE2;  // misaligned store
          else begin
            // a plain store or a trap drops the reservation (single-hart approximation)
            if (d_mem_we || ex_trap) resv_valid <= 1'b0;
            pc <= next_pc; state <= S_FETCH;
          end
        end
        // ---- LMUL=2 arithmetic 2nd register beat (lg=1); writes v[rd+1] -------
        S_VARITH2: begin
          lg <= 1'b0; pc <= next_pc; state <= S_FETCH;
        end
        // ---- AMO read (M[rs1] -> amo_t); LR.W also sets the reservation ------
        S_AMO_LD: begin
          amo_t <= dmem_rdata;                   // capture original word
          if (is_lr) begin                       // LR.W: load-only, sets reservation
            resv_valid <= 1'b1; resv_addr <= {rdata1[XLEN-1:2],2'b00};
            pc <= next_pc; state <= S_FETCH;
          end else begin
            state <= S_AMO_ST;                   // AMO<op> / SC-success: write beat
          end
        end
        // ---- AMO write-back beat (store op-result / SC data); commits --------
        S_AMO_ST: begin
          resv_valid <= 1'b0;                    // successful SC / AMO clears resv
          pc <= next_pc; state <= S_FETCH;
        end
        S_LOAD: begin
          if (mis) begin ld_w0 <= dmem_rdata; state <= S_LOAD2; end  // capture beat0
          else     begin pc <= next_pc; state <= S_FETCH; end
        end
        S_LOAD2:  begin pc <= next_pc; state <= S_FETCH; end
        S_STORE2: begin resv_valid <= 1'b0; pc <= next_pc; state <= S_FETCH; end
        S_MD:   if (md_done) begin pc <= next_pc; state <= S_FETCH; end
        S_VLD: begin
          unique case (vcnt[1:0])   // capture lanes 0..2; lane 3 written via vld_full
            2'd0: vld_data[31:0]  <= dmem_rdata;
            2'd1: vld_data[63:32] <= dmem_rdata;
            default: vld_data[95:64] <= dmem_rdata;
          endcase
          if (vld_last) begin pc <= next_pc; state <= S_FETCH; end
          else vcnt <= vcnt + 3'd1;
        end
        S_VST: begin
          if (vst_last) begin pc <= next_pc; state <= S_FETCH; end
          else vcnt <= vcnt + 3'd1;
        end
        S_RVLD: begin  // stage within-group lane; current lane folded via rvv_ld_y
          unique case (rvv_mem_ln)
            2'd0: vld_data[31:0]  <= dmem_rdata;
            2'd1: vld_data[63:32] <= dmem_rdata;
            default: vld_data[95:64] <= dmem_rdata;
          endcase
          if (rvv_mem_last) begin pc <= next_pc; state <= S_FETCH; end
          else vcnt <= vcnt + 3'd1;
        end
        S_RVST: begin
          if (rvv_mem_last) begin pc <= next_pc; state <= S_FETCH; end
          else vcnt <= vcnt + 3'd1;
        end
`ifdef RISCV_DEBUG
        // ---- debug park + resume ---------------------------------------------
        // While in S_HALTED the core retires nothing (commit does not include
        // S_HALTED) and holds pc/dpc/GPRs. Abstract-command servicing (above)
        // reads/writes GPRs and the debug CSRs in place. A resumereq restores
        // dpc -> pc (dpc may have been overwritten by the DM) and re-fetches;
        // any debug-written GPR value is already committed in the regfile and is
        // therefore in effect for the resumed program.
        S_HALTED: begin
          if (dbg_resumereq_i) begin
            pc       <= dpc;
            dbg_mode <= 1'b0;
            state    <= S_FETCH;
          end
        end
`endif
        default: state <= S_FETCH;
      endcase
    end
  end

  // ---- retire trace --------------------------------------------------------
  assign retire_valid  = commit;
  assign retire_pc     = pc;
  assign retire_instr  = instr;
  assign retire_rd_we  = rf_we;
  assign retire_rd     = rd;
  assign retire_rd_val = wb_value;

`ifdef RISCV_FORMAL
  // ==========================================================================
  // RVFI retirement port (standard RISC-V Formal Interface).
  //
  // MIST-EP1 is a MULTI-CYCLE core: an instruction walks S_FETCH -> S_EXEC ->
  // (optional mem/md/vector states) and asserts `commit` for exactly one cycle
  // when it retires. At most one instruction retires per cycle, so a single
  // RVFI channel is exact — no multi-issue serialization is needed. RVFI is
  // driven directly from the committing instruction's live datapath signals in
  // the commit cycle (the same signals the retire-trace port uses).
  //
  // MEMORY: scalar aligned load/store report the accessed word, its byte mask,
  // and the word data at commit. A misaligned scalar access commits on its 2nd
  // (upper-word) beat; RVFI then reports that upper beat only — a documented
  // single-channel limitation (the directed RVFI program below uses only
  // aligned accesses). Vector/RVV/AMO mem traffic is not surfaced on the scalar
  // rvfi_mem_* fields (rmask/wmask read 0 for those); their register retirement
  // (rd / vd via the trace) is still exact.
  // ==========================================================================
  logic [63:0] rvfi_order_r;
  logic        rvfi_intr_r;      // was the *previous* retire a trap redirect?
  always_ff @(posedge clk) begin
    if (rst) begin
      rvfi_order_r <= 64'd0;
      rvfi_intr_r  <= 1'b0;
    end else if (commit) begin
      rvfi_order_r <= rvfi_order_r + 64'd1;
      // the instruction retiring *after* a trapping one is entered via mtvec.
      rvfi_intr_r  <= ex_trap;
    end
  end

  // --- scalar memory retirement (aligned load/store) ------------------------
  // Effective byte address = rs1 + imm (== alu_y for load/store), word-aligned.
  wire rvfi_is_load_c  = (state==S_LOAD && !mis) || (state==S_LOAD2);
  wire rvfi_is_store_c = (state==S_EXEC && d_mem_we && !ex_trap && !mis) ||
                         (state==S_STORE2);
  // byte mask for the committing scalar access, from width + low address bits.
  wire [3:0] rvfi_bmask =
      (d_mem_width==2'd0) ? (4'b0001 << alu_y[1:0]) :
      (d_mem_width==2'd1) ? (alu_y[1] ? 4'b1100 : 4'b0011) : 4'b1111;

  assign rvfi_valid     = commit;
  assign rvfi_order     = rvfi_order_r;
  assign rvfi_insn      = instr;
  assign rvfi_trap      = ex_trap;
  assign rvfi_halt      = 1'b0;
  assign rvfi_intr      = rvfi_intr_r;
  assign rvfi_mode      = 2'b11;                 // M-mode only
  assign rvfi_ixl       = 2'b01;                 // XLEN=32
  assign rvfi_rs1_addr  = rs1;
  assign rvfi_rs2_addr  = rs2;
  assign rvfi_rs1_rdata = rdata1;
  assign rvfi_rs2_rdata = rdata2;
  assign rvfi_rd_addr   = rf_we ? rd       : 5'd0;
  assign rvfi_rd_wdata  = rf_we ? wb_value : 32'd0;
  assign rvfi_pc_rdata  = pc;
  assign rvfi_pc_wdata  = next_pc;
  assign rvfi_mem_addr  = {alu_y[XLEN-1:2], 2'b00};
  assign rvfi_mem_rmask = rvfi_is_load_c  ? rvfi_bmask : 4'd0;
  assign rvfi_mem_wmask = rvfi_is_store_c ? rvfi_bmask : 4'd0;
  assign rvfi_mem_rdata = dmem_rdata;
  assign rvfi_mem_wdata = dmem_wdata;
`endif
endmodule
