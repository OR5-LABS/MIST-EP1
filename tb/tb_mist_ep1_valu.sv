// tb_mist_ep1_valu.sv - every custom vector operation against a separately written reference, for random and
// extreme operands.
`timescale 1ns/1ps
module tb_mist_ep1_valu;
  logic [2:0] vop; logic [1:0] bank; logic [127:0] a, b, y; logic [31:0] s;
  mist_ep1_valu dut (.vop, .bank, .a, .b, .y, .scalar_y(s));
  function automatic logic [31:0] pick(); case ($urandom % 8) 0: return 0; 1: return 32'hFFFF_FFFF; 2: return 32'h8000_0000; 3: return 32'h7FFF_FFFF; 4: return $urandom % 64; default: return $urandom; endcase endfunction
  function automatic logic [31:0] ref_lane(input int op, input logic [31:0] p, q);
    longint sp = longint'($signed(p)), sq = longint'($signed(q)); int n = int'(q[4:0]); logic [63:0] w;
    case (op)
      0: begin w = 64'(p) + 64'(q); return w[31:0]; end   1: begin w = 64'(p) + 64'(~q) + 64'd1; return w[31:0]; end
      2: begin w = 64'(p) * 64'(q); return w[31:0]; end   3: return (p | q) & ~(p & q);
      4: return ~(~p | ~q);                               5: return ~(~p & ~q);
      6: return sp <= sq ? p : q;                         7: return sp >= sq ? p : q;
      8: begin w = 64'(p) << n; return w[31:0]; end       9: begin w = {32'd0, p} >> n; return w[31:0]; end
      10: begin w = {{32{p[31]}}, p} >> n; return w[31:0]; end
      default: return {1'b0, p} <= {1'b0, q} ? p : q;
    endcase
  endfunction
  int bad = 0, n = 0; longint d;
  initial begin
    for (int t = 0; t < 40000; t++) begin
      for (int i = 0; i < 4; i++) begin a[32*i +: 32] = pick(); b[32*i +: 32] = pick(); end
      for (int k = 0; k < 12; k++) begin bank = 2'(k / 4); vop = 3'(k % 4); #1; for (int i = 0; i < 4; i++) begin n++; if (y[32*i +: 32] !== ref_lane(k, a[32*i +: 32], b[32*i +: 32])) begin bad++; if (bad < 5) $display("bank %0d funct3 %0d lane %0d wrong", bank, vop, i); end end end
      d = 0; for (int i = 0; i < 4; i++) d += longint'($signed(a[32*i +: 32])) * longint'($signed(b[32*i +: 32])); bank = 0; vop = 6; #1; n++; if (s !== d[31:0]) bad++;
      d = 0; for (int i = 0; i < 4; i++) d += longint'(a[32*i +: 32]); bank = 1; vop = 6; #1; n++; if (s !== d[31:0]) bad++;
      bank = 0; vop = 7; #1; n++; if (s !== a[31:0]) bad++;
    end
    $display("%0d results", n); if (bad == 0) $display("VALU: PASS"); else $display("VALU: FAIL (%0d wrong)", bad); $finish;
  end
endmodule
