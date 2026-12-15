/* ESP32-C6, image loaded into HP SRAM by the ROM loader (0x40800000,
   512 KiB). Only the low 128 KiB are used: the ROM keeps its own data and
   stack at the top of SRAM. Flash is neither read nor written. */
MEMORY { RAM (rwx) : ORIGIN = 0x40800000, LENGTH = 128K }
ENTRY(_start)
SECTIONS
{
  .text : { KEEP(*(.text.start)) *(.text .text.*) *(.rodata .rodata.* .srodata .srodata.*) } > RAM
  .data : ALIGN(4) { *(.data .data.* .sdata .sdata.*) *(.got .got.*) } > RAM
  .bss (NOLOAD) : ALIGN(4) { __bss_start = .; *(.bss .bss.* .sbss .sbss.* COMMON) . = ALIGN(4); __bss_end = .; } > RAM
  __stack_top = ORIGIN(RAM) + LENGTH(RAM);
}
