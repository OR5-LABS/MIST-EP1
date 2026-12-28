// ============================================================================
// mist_ep1_vregfile.sv — 32 x 128-bit vector register file (v0..v31).
//
// RVV 1.0 requires 32 architectural vector registers. VLEN = 128 bits here, so
// each register holds VLEN/SEW = 4 x int32 elements at SEW=32/LMUL=1.
//
// Four async read ports (vd1/vd2 for vs1/vs2, vd3 for the vmacc accumulator vd,
// vd0 for the v0 mask register) and one sync write port.
// No hard-wired-zero convention (v0 is a real register in RVV).
// ============================================================================
module mist_ep1_vregfile (
  input  logic         clk,
  input  logic [4:0]   va1,
  input  logic [4:0]   va2,
  input  logic [4:0]   va3,
  output logic [127:0] vd1,
  output logic [127:0] vd2,
  output logic [127:0] vd3,
  output logic [127:0] vd0,       // v0 (mask source) — dedicated read port
  input  logic         vwe,
  input  logic [4:0]   vwa,
  input  logic [127:0] vwd
);
  logic [127:0] v [0:31];
  integer vi;
  initial for (vi = 0; vi < 32; vi = vi + 1) v[vi] = '0;   // deterministic power-up
  assign vd1 = v[va1];
  assign vd2 = v[va2];
  assign vd3 = v[va3];
  always_ff @(posedge clk) if (vwe) v[vwa] <= vwd;
  // v0 has a copy in flip-flops: a fourth, fixed read port would keep the array out of the FPGA's LUT memory
  logic [127:0] v0;
  initial v0 = '0;
  always_ff @(posedge clk) if (vwe && vwa == 5'd0) v0 <= vwd;
  assign vd0 = v0;
endmodule
