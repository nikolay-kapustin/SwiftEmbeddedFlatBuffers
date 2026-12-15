/* ESP32-C6 startup for an image the ROM loader put into SRAM. The CPU only
   has vectored interrupts: mtvec needs a 256-byte aligned table, whose
   entry 0 also takes every exception. */
    .section .text.start, "ax"
    .global _start
_start:
    csrci mstatus, 8           /* MIE off: no interrupt handlers here */
    la sp, __stack_top
    la t0, vectors
    ori t0, t0, 1
    csrw mtvec, t0
    la t0, __bss_start
    la t1, __bss_end
1:  bgeu t0, t1, 2f
    sw zero, 0(t0)
    addi t0, t0, 4
    j 1b
2:  call fb_board_main         /* board.c: never returns */
3:  j 3b

    .balign 256
    .option push
    .option norvc              /* every entry is exactly 4 bytes */
vectors:
    .rept 32
    j trap
    .endr
    .option pop

trap:
    la sp, __stack_top         /* the old stack may be the problem */
    csrr a0, mcause
    csrr a1, mepc
    csrr a2, mtval
    call fb_board_trap
4:  j 4b
