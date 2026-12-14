/* Cortex-M0 startup for QEMU `-M microbit` (nRF51: flash at 0, 16 KiB RAM).
   Result is reported through ARM semihosting SYS_EXIT: QEMU exits with 0 for
   ADP_Stopped_ApplicationExit and non-zero otherwise. */
    .syntax unified
    .cpu cortex-m0
    .thumb

    .section .vectors, "a"
    .global __vectors
__vectors:
    .word __stack_top          /* initial SP */
    .word Reset_Handler        /* Reset (Thumb bit set by .thumb_func) */
    .word Fault_Handler        /* NMI */
    .word Fault_Handler        /* HardFault */
    .rept 12
    .word Fault_Handler        /* reserved, SVCall, PendSV, SysTick */
    .endr

    .text
    .thumb_func
    .global Reset_Handler
Reset_Handler:
    ldr r0, =__data_start
    ldr r1, =__data_end
    ldr r2, =__data_load
1:  cmp r0, r1
    bhs 2f
    ldr r3, [r2]
    str r3, [r0]
    adds r0, #4
    adds r2, #4
    b 1b
2:  ldr r0, =__bss_start
    ldr r1, =__bss_end
    movs r3, #0
3:  cmp r0, r1
    bhs 4f
    str r3, [r0]
    adds r0, #4
    b 3b
4:  bl fb_main               /* stack.c: runs and measures the probes */
    cmp r0, #42
    bne fb_platform_fail
    movs r0, #0x18             /* SYS_EXIT */
    ldr r1, =0x20026           /* ADP_Stopped_ApplicationExit -> exit 0 */
    bkpt 0xab
5:  b 5b

    .thumb_func
    .global fb_platform_fail
fb_platform_fail:
    .thumb_func
    .global Fault_Handler
Fault_Handler:
    movs r0, #0x18             /* SYS_EXIT */
    ldr r1, =0x20023           /* ADP_Stopped_RunTimeErrorUnknown -> exit 1 */
    bkpt 0xab
6:  b 6b
    .pool
