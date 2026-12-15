// Stack high-water mark of the probe entry points on the MCU images
// (Cortex-M0, RV32). The free RAM between the end of .bss and the current
// stack pointer is painted with a pattern, the entry point runs, and the
// lowest overwritten word gives the peak depth. The result is printed
// (semihosting on Cortex-M0, the virt UART on RV32, the board's console
// with FB_BOARD) as
//   stack <name>: <bytes> bytes
// Called from the startup code instead of fb_probe; returns 42 on success.

#include <stdint.h>

extern uint32_t fb_probe(uint32_t);
extern uint32_t fb_probe_large_struct(uint32_t);
extern uint32_t fb_probe_telemetry(uint32_t);
extern uint32_t fb_corpus_main(void);  // corpus.c
extern char __bss_end[];
#if defined(FB_BOARD)
extern void fb_platform_write(const char *);  // the board's console
#endif

#define FB_PATTERN 0xA5A5A5A5u
#define FB_MARGIN 64u  // not painted below the current SP, but counted in the result

static uintptr_t current_sp(void) {
    uintptr_t sp;
#if defined(__ARM_EABI__)
    __asm__ volatile("mov %0, sp" : "=r"(sp));
#elif defined(__riscv)
    __asm__ volatile("mv %0, sp" : "=r"(sp));
#else
#error "unsupported target"
#endif
    return sp;
}

void fb_put_text(const char *s) {
#if defined(FB_BOARD)
    fb_platform_write(s);
#elif defined(__ARM_EABI__)
    // ARM semihosting SYS_WRITE0: r0 = 0x04, r1 = NUL-terminated string.
    register uint32_t r0 __asm__("r0") = 0x04;
    register const char *r1 __asm__("r1") = s;
    __asm__ volatile("bkpt 0xab" : "+r"(r0) : "r"(r1) : "memory");
#elif defined(__riscv)
    // QEMU virt 16550 UART transmit register.
    volatile unsigned char *uart = (volatile unsigned char *)0x10000000u;
    while (*s) *uart = (unsigned char)*s++;
#endif
}

// Decimal without division: ARMv6-M has no divide instruction.
void fb_put_number(uint32_t value) {
    static const uint32_t powers[] = {
        1000000000u, 100000000u, 10000000u, 1000000u, 100000u,
        10000u, 1000u, 100u, 10u, 1u};
    char text[11];
    int length = 0;
    for (unsigned i = 0; i < sizeof powers / sizeof powers[0]; ++i) {
        char digit = '0';
        while (value >= powers[i]) {
            value -= powers[i];
            ++digit;
        }
        if (digit != '0' || length > 0 || powers[i] == 1u) text[length++] = digit;
    }
    text[length] = 0;
    fb_put_text(text);
}

// Never inlined: its own frame stays above the painted region.
__attribute__((noinline)) uint32_t fb_measure(
    uint32_t (*entry)(uint32_t), uint32_t argument, const char *name) {
    uintptr_t top = (current_sp() - FB_MARGIN) & ~(uintptr_t)3u;
    uintptr_t bottom = ((uintptr_t)__bss_end + 3u) & ~(uintptr_t)3u;
    for (volatile uint32_t *p = (volatile uint32_t *)bottom; (uintptr_t)p < top; ++p) {
        *p = FB_PATTERN;
    }
    uint32_t result = entry(argument);
    volatile uint32_t *p = (volatile uint32_t *)bottom;
    while ((uintptr_t)p < top && *p == FB_PATTERN) ++p;
    if ((uintptr_t)p == bottom) {
        fb_put_text("stack ");
        fb_put_text(name);
        fb_put_text(": overflow of the painted region\n");
        return 0;
    }
    fb_put_text("stack ");
    fb_put_text(name);
    fb_put_text(": ");
    fb_put_number((uint32_t)(top + FB_MARGIN - (uintptr_t)p));
    fb_put_text(" bytes\n");
    return result;
}

uint32_t fb_main(void) {
    uint32_t result = fb_measure(fb_probe, 41, "fb_probe");
    if (result != 42u) return result;
    result = fb_measure(fb_probe_large_struct, 41, "fb_probe_large_struct");
    if (result != 42u) return result;
    result = fb_measure(fb_probe_telemetry, 41, "fb_probe_telemetry");
    if (result != 42u) return result;
#if defined(FB_NO_CORPUS)
    return 42u;  // the image whose code size is measured
#else
    return fb_corpus_main();
#endif
}
