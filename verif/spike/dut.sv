// MIST-EP1 with memories that answer in the same cycle. The outputs are registered: they describe the
// instruction that finished in the previous cycle, and the state before it.
module dut #(parameter bit SECURE = 0) (
  input wire clk, rst, input wire [2:0] irq,      // external, software, timer
  output logic rv, output logic [31:0] rpc, rin, output logic rwe, output logic [4:0] rrd, output logic [31:0] rval,
  output logic rtrap, rirq, output logic [2:0] rmip, rimip, rhigh,   // it trapped; an interrupt was taken before it; lines: seen by it, at the interrupt, high all the time
  output logic wv, output logic [31:0] wa, wd, output logic [3:0] wb,
  output logic [1:0] c_prv, output logic [31:0] c_mstatus, c_mie, c_mtvec, c_mscratch, c_mepc, c_mcause, c_mtval,
  output logic [2:0] c_mseccfg, output logic [63:0] c_pmpcfg, output logic [31:0] c_pmpaddr [0:7],
  output wire [127:0] c_v [0:31], output wire [31:0] c_vl, c_vtype);          // the vector state now, after the instruction
  wire [31:0] ia, da, dw; wire dre, dwe; wire [3:0] dbe; wire cv, cwe; wire [31:0] cpc, cin, cval; wire [4:0] crd;
  logic [31:0] mem [0:65535] /*verilator public_flat_rw*/;
  wire [31:0] ir = mem[ia[17:2]], dr = dre ? mem[da[17:2]] : 32'hDEAD_BEEF;   // garbage unless requested
  wire trap = c.ex_trap, ev = !rst && (cv || trap);        // a load that traps does not commit
  logic pend; logic [2:0] pmip, high;
  always_ff @(posedge clk) begin
    if (dwe && !rst) for (int i = 0; i < 4; i++) if (dbe[i]) mem[da[17:2]][8*i +: 8] <= dw[8*i +: 8];
    wv <= dwe && !rst; wa <= da; wd <= dw; wb <= dbe; rv <= ev; high <= ev ? '1 : high & irq;
    if (ev) begin
      rpc <= cpc; rin <= cin; rwe <= cwe; rrd <= crd; rval <= cval; rtrap <= trap; rmip <= irq; rimip <= pmip; rirq <= pend; rhigh <= high & irq; pend <= 1'b0;
      c_prv <= c.u_csr.priv; c_mie <= c.u_csr.mie; c_mtvec <= c.u_csr.mtvec; c_mscratch <= c.u_csr.mscratch; c_mepc <= c.u_csr.mepc; c_mcause <= c.u_csr.mcause; c_mtval <= c.u_csr.mtval;
      c_mstatus <= {c.u_csr.mstatus[10:9] == 2'b11, c.u_csr.mstatus[30:13], 2'b11, c.u_csr.mstatus[10:0]};   // as software reads it
      c_mseccfg <= 3'd0; c_pmpcfg <= 64'd0; for (int i = 0; i < 8; i++) c_pmpaddr[i] <= 32'd0;
    end
    if (rst) begin pend <= 1'b0; rirq <= 1'b0; high <= '0; end
  end
  mist_ep1_core c (.clk, .rst, .imem_addr(ia), .imem_rdata(ir), .dmem_addr(da), .dmem_re(dre), .dmem_we(dwe), .dmem_be(dbe), .dmem_wdata(dw), .dmem_rdata(dr),
    .retire_valid(cv), .retire_pc(cpc), .retire_instr(cin), .retire_rd_we(cwe), .retire_rd(crd), .retire_rd_val(cval));
  for (genvar i = 0; i < 32; i++) assign c_v[i] = c.u_vrf.v[i];
  assign c_vl = c.vl_r, c_vtype = c.vtype_r;
endmodule
