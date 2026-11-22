// ============================================================================
// tb_mist_ep1_isa.sv — testbench for the OFFICIAL riscv-tests suites.
//
//   vvp sim/tb_mist_ep1_isa +HEX=build/isa/rv32ui-add.hex
//
// It instantiates the unmodified mist_ep1_soc, only re-parameterized:
//   * RESET_PC  = 0x8000_0000 (DRAM_BASE), because the riscv-tests "p"
//     environment links code and data contiguously into one region and the
//     only region mist_ep1_soc lets the data port write is DRAM.
//   * 64 KB of instruction memory and 64 KB of DRAM, so the largest test
//     images fit.
// The image is loaded into BOTH memories: instruction fetch reads `imem`,
// loads/stores read/write `dram`, and both are backed by the same initial
// contents, so a single flat image behaves like the unified RAM the tests
// expect. (A test that WRITES instructions it then executes — rv32ui/fence_i —
// cannot work under this split and is reported as SKIP by run_isa.sh.)
//
// Exit protocol: a store to tohost (0x2000_0000) ends the run.
//   tohost == 1  -> PASS;  otherwise FAIL (riscv-tests encodes the failing
//   test number as (TESTNUM<<1)|1, an unhandled trap as TESTNUM|1337).
// ============================================================================
`timescale 1ns/1ps

module tb_mist_ep1_isa;
  localparam int unsigned WORDS = 16384;          // 64 KB imem + 64 KB dram

  logic clk = 1'b0;
  always #5 clk = ~clk;
  logic rst;

  logic [31:0] tohost;
  logic        tohost_we;
  logic        retire_valid;
  logic [31:0] retire_pc, retire_instr, retire_rd_val;
  logic        retire_rd_we;
  logic [4:0]  retire_rd;

  mist_ep1_soc #(
    .IMEM_WORDS(WORDS), .DRAM_WORDS(WORDS), .RESET_PC(32'h8000_0000)
  ) dut (
    .clk(clk), .rst(rst),
    .tohost(tohost), .tohost_we(tohost_we),
    .retire_valid(retire_valid), .retire_pc(retire_pc),
    .retire_instr(retire_instr), .retire_rd_we(retire_rd_we),
    .retire_rd(retire_rd), .retire_rd_val(retire_rd_val)
  );

  string  hex_file;
  integer i, trace_en;

  initial begin
    if (!$value$plusargs("HEX=%s", hex_file)) begin
      $display("[TB] FATAL: no +HEX=<file> given");
      $finish;
    end
    trace_en = 0;
    if ($value$plusargs("TRACE=%d", trace_en)) ;

    for (i = 0; i < WORDS; i = i + 1) begin
      dut.imem[i] = 32'h0000_0000;
      dut.dram[i] = 32'h0000_0000;
    end
    $readmemh(hex_file, dut.imem);
    $readmemh(hex_file, dut.dram);

    if ($test$plusargs("VCD")) begin
      $dumpfile("tb_mist_ep1_isa.vcd");
      $dumpvars(0, tb_mist_ep1_isa);
    end

    rst = 1'b1;
    repeat (4) @(posedge clk);
    rst = 1'b0;
  end

  integer cycle = 0;
  always @(posedge clk) begin
    if (!rst) cycle <= cycle + 1;
    if (!rst && trace_en && retire_valid)
      $display("[T] cyc=%0d pc=%08x instr=%08x rdwe=%0d rd=%0d rdval=%08x",
               cycle, retire_pc, retire_instr, retire_rd_we, retire_rd, retire_rd_val);
    if (tohost_we) begin
      $display("[TB] tohost write: 0x%08x at cycle %0d", tohost, cycle);
      // riscv-tests encodes a failing test as (TESTNUM<<1)|1 and an unhandled
      // trap as TESTNUM|1337, so report the raw code plus the shifted number.
      if (tohost == 32'd1) $display("[TB] PASS");
      else                 $display("[TB] FAIL (tohost=0x%08x, riscv-test %0d)",
                                    tohost, tohost >> 1);
      $finish;
    end
    if (cycle > 400000) begin
      $display("[TB] TIMEOUT — no tohost write after %0d cycles", cycle);
      $finish;
    end
  end
endmodule
