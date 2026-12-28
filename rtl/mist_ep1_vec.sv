// ============================================================================
// mist_ep1_vec.sv — vector unit of MIST-EP1: a subset of RVV 1.0 (VLEN 128, SEW 32,
// LMUL 1 and 2) and the custom packed-SIMD instructions (opcode custom-0).
//
// The core hands over an instruction by staying in its state S_VEC (`active`), with
// instr, rs1 and rs2 in registers. Every step starts and ends in registers:
//   c1  decode; read the vector registers (beat 0)
//   c2  the core takes the trap (`done`, `trap`) or goes on (`done`): arithmetic
//       finishes in the background; multiply; read beat 1 (LMUL 2)
//   c3  add, compare, select          c4  write
// Loads, stores and instructions with a scalar result keep the core waiting.
//
//   vsetvli / vsetivli / vsetvl   any other vtype sets vill and vl = 0
//   vle32.v / vse32.v             unit-stride, maskable
//   vlse32.v / vsse32.v           strided, maskable; the stride must be a multiple of 4
//   vadd.vv vadd.vx vsub.vv vsub.vx vminu.vv                         maskable
//   vmul.vv vmul.vx vmulhu.vv vmulhu.vx vmacc.vv vnmsac.vx           maskable
//   vmseq.vv                      one bit per element, maskable
//   vmerge.vvm vmerge.vxm vmv.v.v vmv.v.x vmv.x.s
// Tail and masked-off elements are undisturbed, whatever vta and vma say. Everything else in
// these opcodes is an illegal instruction, and so are these instructions with vill = 1 or
// mstatus.VS = 0. vstart is always 0: no instruction stops in the middle.
//
// Custom-0, funct3 = operation, funct7 = bank (vd = vs1 op vs2 on all four elements):
//   bank 0: VADD VSUB VMUL VXOR, VLOAD vd,(rs1), VSTORE vs2,(rs1), VDOT rd, VMV.X.S rd
//   bank 1: VAND VOR VMIN VMAX, VREDSUM rd (funct3 6)     bank 2: VSLL VSRL VSRA VMINU
// ============================================================================
module mist_ep1_vec (
  input  logic         clk, rst,
  input  logic         active,           // the core is in S_VEC with a vector instruction
  input  logic [31:0]  instr, rs1_val, rs2_val,
  input  logic         vs_off,           // mstatus.VS = 0
  output logic         done,             // the core may finish the instruction in this cycle
  output logic         trap,             // with done: it traps instead
  output logic [3:0]   cause,            // 2 illegal, 4 load, 6 store address misaligned
  output logic         rd_we,            // with done: result for x[rd]
  output logic [31:0]  rd_val,
  output logic         dirty,            // with done: the vector state changed
  // data memory, timing as in mist_es_core.sv
  output logic [31:0]  addr,
  output logic         re, we,
  output logic [31:0]  wdata,
  input  logic [31:0]  rdata,
  input  logic         stall
);
  // ---- instruction fields ----------------------------------------------------
  wire [6:0] op  = instr[6:0];
  wire [2:0] f3  = instr[14:12];
  wire [5:0] f6  = instr[31:26];
  wire       vm  = instr[25];
  wire [4:0] rs1 = instr[19:15], rs2 = instr[24:20], rd = instr[11:7];
  wire is_cus  = (op == 7'b0001011), is_opv = (op == 7'b1010111);
  wire is_vl   = (op == 7'b0000111), is_vs  = (op == 7'b0100111);
  wire is_csr  = (op == 7'b1110011);

  // ---- vl, vtype, vcsr ---------------------------------------------------------
  logic [3:0] vl_r;                      // 0..8
  logic       vill, lmul2, vta, vma;
  logic [2:0] vcsr_r;                    // {vxrm, vxsat}
  wire [31:0] vtype_v = vill ? 32'h8000_0000 : {24'd0, vma, vta, 3'b010, 2'b00, lmul2};

  // ---- decode -------------------------------------------------------------------
  wire vv = is_opv && f3 == 3'b000, mv = is_opv && f3 == 3'b010, vx = is_opv && f3 == 3'b100, mx = is_opv && f3 == 3'b110;
  wire cfg     = is_opv && f3 == 3'b111;
  wire setivli = cfg && instr[31:30] == 2'b11, setvli = cfg && !instr[31], setvl = cfg && instr[31:25] == 7'b1000000;
  localparam logic [4:0] A_ADD = 0, A_SUBAB = 1, A_SUBBA = 2, A_MUL = 3, A_MULHU = 4, A_MACC = 5, A_NMSAC = 6, A_XOR = 7, A_AND = 8, A_OR = 9,
                         A_MIN = 10, A_MAX = 11, A_MINU = 12, A_SLL = 13, A_SRL = 14, A_SRA = 15, A_A = 16, A_MERGE = 17, A_SEQ = 18;
  logic [4:0] alu;
  logic       arith, opx, uses1, uses2;
  always_comb begin
    alu = A_ADD; arith = 1'b1; opx = vx | mx; uses1 = vv | mv; uses2 = 1'b1;
    if (is_cus) begin
      opx = 1'b0; arith = (f3 <= 3'd3);
      case ({instr[26:25], f3[1:0]})
        4'h0: alu = A_ADD; 4'h1: alu = A_SUBAB; 4'h2: alu = A_MUL; 4'h3: alu = A_XOR;
        4'h4: alu = A_AND; 4'h5: alu = A_OR;    4'h6: alu = A_MIN; 4'h7: alu = A_MAX;
        4'h8: alu = A_SLL; 4'h9: alu = A_SRL;   4'hA: alu = A_SRA; default: alu = A_MINU;
      endcase
    end else case (f6)
      6'b000000: begin alu = A_ADD;   arith = vv | vx; end                      // vadd
      6'b000010: begin alu = A_SUBBA; arith = vv | vx; end                      // vsub: vs2 - vs1, vs2 - x[rs1]
      6'b000100: begin alu = A_MINU;  arith = vv; end
      6'b100101: begin alu = A_MUL;   arith = mv | mx; end
      6'b100100: begin alu = A_MULHU; arith = mv | mx; end
      6'b101101: begin alu = A_MACC;  arith = mv; end
      6'b101111: begin alu = A_NMSAC; arith = mx; end
      6'b011000: begin alu = A_SEQ;   arith = vv; end
      6'b010111: begin alu = vm ? A_A : A_MERGE; arith = (vv | vx) && (!vm || rs2 == 5'd0); uses2 = !vm; end   // vmv.v.*, vmerge
      default:   arith = 1'b0;
    endcase
  end
  wire v_arith = is_opv && !cfg && arith, c_arith = is_cus && arith;
  wire vmvxs   = mv && f6 == 6'b010000 && rs1 == 5'd0 && vm;
  wire unit_s  = f6 == 6'd0 && rs2 == 5'd0, strided = f6 == 6'b000010;
  wire v_mem   = (is_vl | is_vs) && f3 == 3'b110 && (unit_s | strided);
  wire c_mem   = is_cus && (f3 == 3'd4 || f3 == 3'd5), c_red = is_cus && f3 == 3'd6, c_mv = is_cus && f3 == 3'd7;
  wire c_ok    = instr[31:25] == 7'd0 || (instr[31:25] == 7'd1 && (f3 <= 3'd3 || f3 == 3'd6)) || (instr[31:25] == 7'd2 && f3 <= 3'd3);
  wire seq     = alu == A_SEQ;
  // register groups: with LMUL 2 the numbers are even; a masked instruction does not write v0, except a mask;
  // the mask that vmseq.vv writes may overlap a source group in its first register only
  wire badreg  = (lmul2 && ((v_arith && uses1 && rs1[0]) || (v_arith && uses2 && rs2[0]) || (((v_arith && !seq) || v_mem) && rd[0]) ||
                            (v_arith && seq && (rd == rs1 + 5'd1 || rd == rs2 + 5'd1)))) ||
                 (!vm && ((v_arith && !seq) || (v_mem && is_vl)) && rd == 5'd0);
  wire badstride = v_mem && strided && rs2_val[1:0] != 2'b00;             // elements would be misaligned
  // vector CSRs
  wire [11:0] ca   = instr[31:20];
  wire csr_rw      = ca == 12'h008 || ca == 12'h009 || ca == 12'h00A || ca == 12'h00F;
  wire csr_wr      = !(f3[1] && rs1 == 5'd0);                             // csrrs, csrrc with x0 or 0 do not write
  wire [31:0] csr_q = ca == 12'hC20 ? {28'd0, vl_r} : ca == 12'hC21 ? vtype_v : ca == 12'hC22 ? 32'd16 :
                      ca == 12'h009 ? {31'd0, vcsr_r[0]} : ca == 12'h00A ? {30'd0, vcsr_r[2:1]} : ca == 12'h00F ? {29'd0, vcsr_r} : 32'd0;
  wire [2:0] csr_s = f3[2] ? rs1[2:0] : rs1_val[2:0];
  wire [2:0] csr_n = f3[1:0] == 2'b01 ? csr_s : f3[1:0] == 2'b10 ? (csr_q[2:0] | csr_s) : (csr_q[2:0] & ~csr_s);
  wire illegal = is_cus ? !c_ok : is_csr ? (vs_off || (csr_wr && !csr_rw)) :
                 (vs_off || !(setivli || setvli || setvl || ((v_arith || vmvxs || v_mem) && !vill && !badreg && !badstride)));
  wire misal   = rs1_val[1:0] != 2'b00 && (c_mem || (v_mem && vl_r != 4'd0));

  // vset{i}vl{i}: vl = min(AVL, VLMAX)
  wire [31:0] reqvt  = setivli ? {22'd0, instr[29:20]} : setvl ? rs2_val : {21'd0, instr[30:20]};
  wire        keepvl = !setivli && rs1 == 5'd0 && rd == 5'd0;
  wire        vt_ok  = reqvt[31:8] == 24'd0 && reqvt[5:3] == 3'b010 && reqvt[2:1] == 2'b00 &&       // e32, m1 or m2
                       !(keepvl && (vill || lmul2 != reqvt[0]));                                       // keeping vl needs the same VLMAX
  wire [31:0] want   = setivli ? {27'd0, rs1} : rs1 != 5'd0 ? rs1_val : rd != 5'd0 ? 32'hFFFF_FFFF : {28'd0, vl_r};
  wire [3:0]  vlmax  = reqvt[0] ? 4'd8 : 4'd4;
  wire [3:0]  newvl  = !vt_ok ? 4'd0 : (want > {28'd0, vlmax}) ? vlmax : want[3:0];

  // ---- control --------------------------------------------------------------------
  typedef enum logic [2:0] { U_IDLE, U_C2, U_RED1, U_RED2, U_SCAL, U_LOAD, U_STORE } u_e;
  u_e u;
  logic       q_ill, q_mis, q_st, q_scal, q_red, q_mem, q_cfg, q_csr, q_arith, q_two, q_seq, q_vm, q_dirty, q_dot;
  logic [4:0] q_alu, q_rs1, q_rs2, q_rd;
  logic       q_opx;
  logic [31:0] q_x, q_res;               // x[rs1]; scalar result
  logic [3:0] q_vl;                      // elements to process (custom: 4)

  // stages of the arithmetic: M (multiply), A (add, select), W (write)
  logic        m_v, a_v, m_last, a_last, m_beat, a_beat;
  logic [3:0]  m_act, a_act, m_sel, a_sel;
  logic [127:0] m_a, m_b, m_c, a_a, a_b, a_c;
  logic [4:0]  m_alu, a_alu, m_rd, a_rd;
  logic [31:0] a_plo [0:3], a_phi [0:3];
  logic [3:0]  w_we;
  logic [4:0]  w_rd;
  logic [127:0] w_d;

  // ---- register read: beat 0 in c1, beat 1 in c2, stores in U_STORE ------------
  logic [2:0]  cnt;                      // element of a load or store
  logic [4:0]  ra1, ra2, ra3;
  logic [127:0] v1, v2, v3;
  logic [7:0]  v0m;
  mist_ep1_vregfile u_vrf (.clk(clk), .va1(ra1), .va2(ra2), .va3(ra3), .vd1(v1), .vd2(v2), .vd3(v3), .mask(v0m), .vwe(w_we), .vwa(w_rd), .vwd(w_d));
  wire beat1 = (u == U_C2);
  always_comb begin
    ra1 = beat1 ? q_rs1 + 5'd1 : rs1;
    ra2 = beat1 ? q_rs2 + 5'd1 : rs2;
    ra3 = (u == U_STORE) ? q_rd + {4'd0, cnt[2]} : beat1 ? (q_seq ? q_rd : q_rd + 5'd1) : rd;
  end
  // An instruction starts when the one before has left the stages M and A; its last write may still be
  // going on, unless it is to a register that is read now.
  wire conflict = m_v || a_v || (w_we != 4'd0 && (w_rd == rs1 || w_rd == rs2 || w_rd == rd || w_rd == 5'd0));
  wire start    = active && u == U_IDLE && !conflict;
  wire [3:0] n_vl = is_cus ? 4'd4 : vl_r;
  function automatic logic [3:0] below(input logic [3:0] n, input logic hi);       // elements 0..3 or 4..7 below n
    for (int i = 0; i < 4; i++) below[i] = ({1'b0, hi, i[1:0]} < n);
  endfunction

  // ---- c2: tell the core -------------------------------------------------------------
  wire c2    = (u == U_C2);
  wire q_bad = q_ill | q_mis;
  assign trap  = c2 && q_bad;
  assign cause = q_ill ? 4'd2 : q_st ? 4'd6 : 4'd4;
  logic issue, pend, s_v, s_we;
  wire  quiet = !stall && ((u == U_LOAD && !issue && !pend) || (u == U_STORE && !issue && !s_v));
  assign done   = (c2 && (q_bad || !(q_scal || q_mem))) || u == U_SCAL || quiet;
  assign rd_we  = (c2 && !q_bad && (q_cfg | q_csr)) || u == U_SCAL;
  assign rd_val = q_res;
  assign dirty  = done && !trap && q_dirty;

  // ---- loads and stores: one element per cycle -------------------------------------------
  logic [31:0] s_addr, step;             // address of element cnt; distance of the elements
  logic [2:0]  last, p_idx;
  wire act_e = q_vm || v0m[cnt];
  logic [31:0] st_word;
  always_comb case (cnt[1:0]) 2'd0: st_word = v3[31:0]; 2'd1: st_word = v3[63:32]; 2'd2: st_word = v3[95:64]; default: st_word = v3[127:96]; endcase
  logic [31:0] st_addr, st_data;
  assign re    = (u == U_LOAD) && issue && act_e && !stall;
  assign we    = s_v && s_we && !stall;
  assign addr  = (u == U_LOAD) ? s_addr : st_addr;
  assign wdata = st_data;

  // ---- stage A: one element -----------------------------------------------------------------
  function automatic logic [31:0] lane(input logic [4:0] f, input logic [31:0] a, b, c, lo, hi, input logic s);
    case (f)
      A_ADD:   lane = a + b;
      A_SUBAB: lane = a - b;
      A_SUBBA: lane = b - a;
      A_MUL:   lane = lo;
      A_MULHU: lane = hi;
      A_MACC:  lane = c + lo;
      A_NMSAC: lane = c - lo;
      A_XOR:   lane = a ^ b;
      A_AND:   lane = a & b;
      A_OR:    lane = a | b;
      A_MIN:   lane = ($signed(a) < $signed(b)) ? a : b;
      A_MAX:   lane = ($signed(a) > $signed(b)) ? a : b;
      A_MINU:  lane = (a < b) ? a : b;
      A_SLL:   lane = a << b[4:0];
      A_SRL:   lane = a >> b[4:0];
      A_SRA:   lane = $unsigned($signed(a) >>> b[4:0]);
      A_A:     lane = a;
      default: lane = s ? a : b;                     // vmerge
    endcase
  endfunction
  logic [3:0] eq;
  always_comb for (int i = 0; i < 4; i++) eq[i] = a_act[i] ? (a_a[32*i +: 32] == a_b[32*i +: 32]) : a_beat ? a_c[4+i] : a_c[i];
  logic [3:0]  seq_lo;                   // bits of beat 0
  logic [31:0] t01, t23;                 // sums of VDOT and VREDSUM

  always_ff @(posedge clk) begin
    if (rst) begin
      u <= U_IDLE; m_v <= 1'b0; a_v <= 1'b0; w_we <= 4'd0; issue <= 1'b0; pend <= 1'b0; s_v <= 1'b0;
      vl_r <= 4'd0; vill <= 1'b1; lmul2 <= 1'b0; vta <= 1'b0; vma <= 1'b0; vcsr_r <= 3'd0;
    end else begin
      // ---- stages -------------------------------------------------------------
      m_v <= 1'b0;
      if (start || (c2 && q_two && !q_bad)) begin                  // read -> M
        m_v    <= start ? (v_arith | c_arith) : 1'b1;
        m_beat <= !start;
        m_last <= start ? !(v_arith && lmul2) : 1'b1;
        m_a    <= (start ? opx : q_opx) ? {4{start ? rs1_val : q_x}} : v1;
        m_b    <= v2; m_c <= v3;
        m_sel  <= start ? v0m[3:0] : v0m[7:4];
        m_act  <= start ? below(n_vl, 1'b0) & (is_cus || vm || alu == A_MERGE ? 4'hF : v0m[3:0])
                        : below(q_vl, 1'b1) & (q_vm || q_alu == A_MERGE       ? 4'hF : v0m[7:4]);
        m_alu  <= start ? alu : q_alu;
        m_rd   <= start ? rd : q_seq ? q_rd : q_rd + 5'd1;
      end
      a_v <= m_v && !(c2 && q_bad);                                // M -> A; an instruction that traps stops here
      a_beat <= m_beat; a_last <= m_last; a_a <= m_a; a_b <= m_b; a_c <= m_c; a_sel <= m_sel; a_act <= m_act; a_alu <= m_alu; a_rd <= m_rd;
      for (int i = 0; i < 4; i++) {a_phi[i], a_plo[i]} <= {32'd0, m_a[32*i +: 32]} * {32'd0, m_b[32*i +: 32]};
      w_we <= 4'd0;                                                // A -> W
      w_rd <= a_rd;
      for (int i = 0; i < 4; i++) w_d[32*i +: 32] <= lane(a_alu, a_a[32*i +: 32], a_b[32*i +: 32], a_c[32*i +: 32], a_plo[i], a_phi[i], a_sel[i]);
      if (a_v && a_alu == A_SEQ) begin                             // the mask is written at once, with the last beat
        seq_lo    <= eq;
        w_d[31:0] <= a_beat ? {a_c[31:8], eq, seq_lo} : {a_c[31:4], eq};
        w_we      <= {3'd0, a_last};
      end else if (a_v) w_we <= a_act;

      // ---- control ------------------------------------------------------------
      case (u)
        U_IDLE: if (start) begin
          u <= U_C2;
          q_ill <= illegal; q_mis <= misal; q_st <= is_vs || (is_cus && f3 == 3'd5);
          q_arith <= v_arith | c_arith; q_two <= v_arith && lmul2; q_seq <= seq && v_arith; q_vm <= vm || is_cus;
          q_cfg <= cfg; q_csr <= is_csr; q_mem <= c_mem | v_mem; q_red <= c_red; q_dot <= !instr[25]; q_scal <= c_red | c_mv | vmvxs;
          q_dirty <= v_arith | c_arith | cfg | (is_csr && csr_wr) | (v_mem && is_vl) | (is_cus && f3 == 3'd4);
          q_alu <= alu; q_rs1 <= rs1; q_rs2 <= rs2; q_rd <= rd; q_opx <= opx; q_x <= rs1_val; q_vl <= n_vl;
          q_res <= is_csr ? csr_q : cfg ? {28'd0, newvl} : is_cus ? v1[31:0] : v2[31:0];
          cnt <= 3'd0; last <= is_cus ? 3'd3 : vl_r[2:0] - 3'd1; s_addr <= rs1_val; step <= (!is_cus && strided) ? rs2_val : 32'd4;
          issue <= 1'b0;
          if (cfg && !illegal) begin vl_r <= newvl; vill <= !vt_ok; lmul2 <= vt_ok && reqvt[0]; vta <= vt_ok && reqvt[6]; vma <= vt_ok && reqvt[7]; end
          if (is_csr && !illegal && csr_wr) begin
            if (ca == 12'h009) vcsr_r[0] <= csr_n[0]; if (ca == 12'h00A) vcsr_r[2:1] <= csr_n[1:0]; if (ca == 12'h00F) vcsr_r <= csr_n; end
          if (is_cus && f3 == 3'd5) q_rd <= rs2;                   // VSTORE: the data register is vs2
        end
        U_C2: if (q_bad || !(q_scal || q_mem)) u <= U_IDLE;
              else if (q_mem) begin u <= q_st ? U_STORE : U_LOAD; issue <= (q_vl != 4'd0); end
              else u <= q_red ? U_RED1 : U_SCAL;
        U_RED1: begin                                              // products and operands are in stage A
          t01 <= (q_dot ? a_plo[0] : a_a[31:0])  + (q_dot ? a_plo[1] : a_a[63:32]);
          t23 <= (q_dot ? a_plo[2] : a_a[95:64]) + (q_dot ? a_plo[3] : a_a[127:96]);
          u <= U_RED2;
        end
        U_RED2: begin q_res <= t01 + t23; u <= U_SCAL; end
        U_SCAL: u <= U_IDLE;
        U_LOAD: begin
          if (!stall) begin
            pend <= issue && act_e; p_idx <= cnt;
            if (issue) begin s_addr <= s_addr + step; cnt <= cnt + 3'd1; if (cnt == last) issue <= 1'b0; end
            if (pend) begin w_we <= 4'b0001 << p_idx[1:0]; w_rd <= q_rd + {4'd0, p_idx[2]}; w_d <= {4{rdata}}; end
          end
          if (done) u <= U_IDLE;
        end
        U_STORE: begin
          if (!stall) begin
            s_v <= issue; s_we <= act_e; st_addr <= s_addr; st_data <= st_word;
            if (issue) begin s_addr <= s_addr + step; cnt <= cnt + 3'd1; if (cnt == last) issue <= 1'b0; end
          end
          if (done) u <= U_IDLE;
        end
        default: u <= U_IDLE;
      endcase
    end
  end
endmodule
