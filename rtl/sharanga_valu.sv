// ============================================================================
// sharanga_valu.sv — 4-lane (4 x int32) packed-SIMD vector ALU + reductions.
//
// Op = { bank(funct7[1:0]), funct3 } — funct7 banks keep the original encoding
// (bank 0) intact and add new lane ops backward-compatibly:
//   bank 0: 0 VADD  1 VSUB  2 VMUL(lo)  3 VXOR
//   bank 1: 0 VAND  1 VOR   2 VMIN(s)   3 VMAX(s)
//   bank 2: 0 VSLL  1 VSRL  2 VSRA      3 VMINU        (shift by z[4:0] per lane)
// Reductions (funct3=6/7 select at the core; here via scalar_y):
//   VDOT (bank0) / VREDSUM (bank1) -> 32-bit scalar ; VMV.X.S -> lane 0
//
// All bit-selects live in continuous assigns (iverilog-12 discipline).
// ============================================================================
module sharanga_valu (
  input  logic [2:0]   vop,        // funct3
  input  logic [1:0]   bank,       // funct7[1:0]
  input  logic [127:0] a,
  input  logic [127:0] b,
  output logic [127:0] y,
  output logic [31:0]  scalar_y
);
  wire [31:0] a0=a[31:0],  a1=a[63:32],  a2=a[95:64],  a3=a[127:96];
  wire [31:0] b0=b[31:0],  b1=b[63:32],  b2=b[95:64],  b3=b[127:96];

  function automatic [31:0] lane(input [1:0] bk, input [2:0] op,
                                 input [31:0] x, input [31:0] z);
    unique case (bk)
      2'd0: unique case (op)                        // arithmetic / logic
              3'd0: lane = x + z;
              3'd1: lane = x - z;
              3'd2: lane = x * z;
              default: lane = x ^ z;                // VXOR
            endcase
      2'd1: unique case (op)                        // logic / min-max (signed)
              3'd0: lane = x & z;
              3'd1: lane = x | z;
              3'd2: lane = ($signed(x) < $signed(z)) ? x : z;   // VMIN
              default: lane = ($signed(x) > $signed(z)) ? x : z; // VMAX
            endcase
      default: unique case (op)                     // bank 2: shifts / unsigned min
              3'd0: lane = x << z[4:0];              // VSLL
              3'd1: lane = x >> z[4:0];              // VSRL
              3'd2: lane = $signed(x) >>> z[4:0];    // VSRA
              default: lane = (x < z) ? x : z;       // VMINU
            endcase
    endcase
  endfunction

  assign y = { lane(bank,vop,a3,b3), lane(bank,vop,a2,b2),
               lane(bank,vop,a1,b1), lane(bank,vop,a0,b0) };

  wire signed [63:0] dot =
      $signed(a0)*$signed(b0) + $signed(a1)*$signed(b1) +
      $signed(a2)*$signed(b2) + $signed(a3)*$signed(b3);
  wire [31:0] redsum = a0 + a1 + a2 + a3;            // VREDSUM (sum of vs1 lanes)

  // vop 7 = VMV.X.S (lane 0); vop 6 = VDOT (bank0) / VREDSUM (bank1)
  assign scalar_y = (vop == 3'd7) ? a0 :
                    (bank == 2'd1) ? redsum : dot[31:0];
endmodule
