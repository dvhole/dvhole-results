/* reqproof suggested test for Ibex: everything at address 0 (RAM 0x0 to 0xFFFF). */
OUTPUT_ARCH(riscv)
ENTRY(reset)
SECTIONS
{
  . = 0x0;
  .text : { *(.text) }
  /DISCARD/ : { *(.riscv.attributes) *(.comment) }
}
