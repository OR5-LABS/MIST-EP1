// ============================================================================
// mist_ep1_vregfile.sv — 32 x 128-bit vector register file (v0..v31).
//
// VLEN = 128: four elements of 32 bits. Three read ports, one write port with an
// enable for each element, so inactive elements simply keep their value. Four
// arrays of 32 words: this form fits the LUT memory of FPGAs.
// The low bits of v0, the mask, have a copy in flip-flops (a fourth, fixed read port).
// ============================================================================
module mist_ep1_vregfile (
  input  logic         clk,
  input  logic [4:0]   va1, va2, va3,
  output logic [127:0] vd1, vd2, vd3,
  output logic [7:0]   mask,             // v0[7:0]: one bit for each element
  input  logic [3:0]   vwe,              // one enable for each element
  input  logic [4:0]   vwa,
  input  logic [127:0] vwd
);
  for (genvar e = 0; e < 4; e++) begin : g_e
    logic [31:0] v [0:31];
    initial for (int i = 0; i < 32; i++) v[i] = '0;      // deterministic power-up
    always_ff @(posedge clk) if (vwe[e]) v[vwa] <= vwd[32*e +: 32];
    assign vd1[32*e +: 32] = v[va1];
    assign vd2[32*e +: 32] = v[va2];
    assign vd3[32*e +: 32] = v[va3];
  end
  initial mask = '0;
  always_ff @(posedge clk) if (vwe[0] && vwa == 5'd0) mask <= vwd[7:0];
endmodule
