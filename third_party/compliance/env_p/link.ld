/* link.ld -- riscv-tests "p" environment link script for the MIST-EP1 SoC.
   Everything (code, rodata, data, bss) is linked contiguously at DRAM_BASE
   0x8000_0000, which is the only writable region mist_ep1_soc exposes to the
   data port.  tb/tb_mist_ep1_isa.sv loads the same image into the SoC's
   instruction memory and its DRAM, and resets the core to 0x8000_0000.
   Derived from riscv-tests env/p/link.ld (BSD, see ../riscv-tests/LICENSE). */
OUTPUT_ARCH(riscv)
ENTRY(_start)
SECTIONS {
  . = 0x80000000;
  .text.init : { *(.text.init) }
  .text      : { *(.text) *(.text.*) }
  .rodata    : { *(.rodata) *(.rodata.*) *(.srodata*) }
  . = ALIGN(8);
  .tohost    : { *(.tohost) }
  . = ALIGN(8);
  .data      : { *(.data) *(.data.*) *(.sdata*) *(.sdata.*) }
  .bss       : { *(.bss) *(.bss.*) *(.sbss*) *(COMMON) }
  . = ALIGN(8);
  _end = .;
}
