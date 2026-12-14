/* RV32 startup for QEMU `-M virt -bios none` (RAM at 0x80000000).
   Result is reported through the SiFive test finisher at 0x100000:
   0x5555 = pass (exit 0), (code << 16) | 0x3333 = fail (exit code). */
    .section .text.start, "ax"
    .global _start
_start:
    la sp, __stack_top
    la t0, trap
    csrw mtvec, t0
    la t0, __bss_start
    la t1, __bss_end
1:  bgeu t0, t1, 2f
    sw zero, 0(t0)
    addi t0, t0, 4
    j 1b
2:  call fb_main             /* stack.c: runs and measures the probes */
    li t0, 42
    bne a0, t0, fb_platform_fail
    li t1, 0x100000
    li t2, 0x5555
    sw t2, 0(t1)
3:  j 3b

    .global fb_platform_fail
fb_platform_fail:
trap:
    li t1, 0x100000
    li t2, 0x13333
    sw t2, 0(t1)
4:  j 4b
