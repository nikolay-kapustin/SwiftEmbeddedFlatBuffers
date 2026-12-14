/* QEMU virt, `-bios none`: execution starts at 0x80000000. */
MEMORY { RAM (rwx) : ORIGIN = 0x80000000, LENGTH = 128K }
ENTRY(_start)
SECTIONS
{
  .text : { KEEP(*(.text.start)) *(.text .text.*) *(.rodata .rodata.* .srodata .srodata.*) } > RAM
  .data : ALIGN(4) { *(.data .data.* .sdata .sdata.*) *(.got .got.*) } > RAM
  .bss (NOLOAD) : ALIGN(4) { __bss_start = .; *(.bss .bss.* .sbss .sbss.* COMMON) . = ALIGN(4); __bss_end = .; } > RAM
  __stack_top = ORIGIN(RAM) + LENGTH(RAM);
}
