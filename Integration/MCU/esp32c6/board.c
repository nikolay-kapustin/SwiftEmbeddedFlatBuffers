// ESP32-C6 side of the probe image: watchdogs, the built-in USB
// Serial/JTAG console, the cycle counter, and a loop that repeats the same
// probes as the QEMU images plus a measurement of `verifyRoot` alone.
//
// Report, repeated every few seconds (Scripts/esp32c6-run.py reads one):
//   FB-BEGIN ... FB-END PASS | FB-END FAIL

#include <stdint.h>

#define REG(address) (*(volatile uint32_t *)(address))

extern uint32_t fb_main(void);
extern void fb_put_text(const char *);
extern void fb_put_number(uint32_t);
extern uint32_t fb_measure(uint32_t (*)(uint32_t), uint32_t, const char *);

// Integration/Probe/VerifyBench.swift
extern uint32_t fb_bench_build(uint8_t *storage, uint32_t capacity);
extern uint32_t fb_bench_verify(const uint8_t *bytes, uint32_t count);

// --- Console: USB Serial/JTAG --------------------------------------------

#define USB_FIFO REG(0x6000F000u)
#define USB_CONF REG(0x6000F004u)
#define USB_FLUSH 1u
#define USB_FREE 2u

// With nobody reading the port the FIFO stays full: after one long wait the
// output is dropped without waiting until there is room again.
static void put_byte(char c) {
    static uint32_t patience = 2000000u;
    uint32_t left = patience;
    while (!(USB_CONF & USB_FREE)) {
        if (left == 0) { patience = 0; return; }
        --left;
    }
    patience = 2000000u;
    USB_FIFO = (uint8_t)c;
}

void fb_platform_write(const char *s) {
    for (; *s; ++s) {
        if (*s == '\n') put_byte('\r');
        put_byte(*s);
    }
    USB_CONF = USB_FLUSH;
}

static void put_hex(uint32_t value) {
    char text[11] = "0x00000000";
    for (int i = 9; i >= 2; --i, value >>= 4) text[i] = "0123456789abcdef"[value & 15u];
    fb_put_text(text);
}

// --- Watchdogs -----------------------------------------------------------

#define WDT_KEY 0x50D83AA1u

static void disable_watchdogs(void) {
    // Timer groups 0 and 1: configuration 0x48, write protection 0x64.
    static const uint32_t groups[] = {0x60008000u, 0x60009000u};
    for (unsigned i = 0; i < 2; ++i) {
        REG(groups[i] + 0x64u) = WDT_KEY;
        REG(groups[i] + 0x48u) = 0;
        REG(groups[i] + 0x48u) = 1u << 22;  // take the new configuration
        REG(groups[i] + 0x64u) = 0;
    }
    // Low-power watchdog, then the super watchdog (fed by hardware).
    REG(0x600B1C18u) = WDT_KEY;
    REG(0x600B1C00u) = 0;
    REG(0x600B1C18u) = 0;
    REG(0x600B1C20u) = WDT_KEY;
    REG(0x600B1C1Cu) |= 1u << 18;
    REG(0x600B1C20u) = 0;
}

// --- Time ----------------------------------------------------------------

// Espressif's own counter CSRs: event select, enable, count (CPU cycles).
static void start_cycles(void) {
    __asm__ volatile("csrwi 0x7e0, 1\n csrwi 0x7e1, 1");
}

static uint32_t cycles(void) {
    uint32_t value;
    __asm__ volatile("csrr %0, 0x7e2" : "=r"(value));
    return value;
}

// System timer, 16 MHz whatever the CPU clock is.
static uint32_t ticks(void) {
    REG(0x6000A004u) = 1u << 30;
    while (!(REG(0x6000A004u) & (1u << 29))) {}
    return REG(0x6000A044u);
}

// --- Measurement of verifyRoot alone ---------------------------------------

static uint8_t message[640] __attribute__((aligned(8)));
static uint32_t message_size;

static uint32_t verify_once(uint32_t input) {
    return fb_bench_verify(message, message_size) == 21u ? input + 1u : 0;
}

#define RUNS 256u

static int measure_verifier(void) {
    message_size = fb_bench_build(message, sizeof message);
    if (message_size == 0) return 0;
    if (fb_measure(verify_once, 41, "verifyRoot") != 42u) return 0;

    uint32_t best = 0xFFFFFFFFu, worst = 0, total = 0, objects = 0;
    uint32_t t0 = ticks();
    for (uint32_t i = 0; i < RUNS; ++i) {
        uint32_t c0 = cycles();
        objects = fb_bench_verify(message, message_size);
        uint32_t spent = cycles() - c0;
        if (objects != 21u) return 0;
        if (spent < best) best = spent;
        if (spent > worst) worst = spent;
        total += spent;
    }
    uint32_t elapsed = ticks() - t0;
    fb_put_text("verifyRoot: message ");
    fb_put_number(message_size);
    fb_put_text(" bytes, ");
    fb_put_number(objects);
    fb_put_text(" objects, cycles min ");
    fb_put_number(best);
    fb_put_text(" max ");
    fb_put_number(worst);
    fb_put_text(" mean ");
    fb_put_number(total / RUNS);
    fb_put_text("\ncpu clock: ");
    // Rounded down; `elapsed` also holds the loop itself.
    fb_put_number((uint32_t)(total / (elapsed / 16u + 1u)));
    fb_put_text(" MHz (cycles / system timer), ");
    fb_put_number(elapsed / 16u);
    fb_put_text(" us for ");
    fb_put_number(RUNS);
    fb_put_text(" runs\n");
    return 1;
}

// --- Entry points of startup.S and runtime.c -------------------------------

static void wait_seconds(uint32_t seconds) {
    uint32_t t0 = ticks();
    while (ticks() - t0 < seconds * 16000000u) {}
}

__attribute__((noreturn)) void fb_board_main(void) {
    disable_watchdogs();
    start_cycles();
    for (uint32_t round = 1;; ++round) {
        fb_put_text("\nFB-BEGIN esp32c6 round ");
        fb_put_number(round);
        fb_put_text("\n");
        uint32_t result = fb_main();
        int ok = result == 42u;
        if (!ok) {
            fb_put_text("probe result ");
            put_hex(result);
            fb_put_text("\n");
        }
        if (ok && !measure_verifier()) {
            fb_put_text("verifyRoot: wrong result\n");
            ok = 0;
        }
        fb_put_text(ok ? "FB-END PASS\n" : "FB-END FAIL\n");
        wait_seconds(3);
    }
}

__attribute__((noreturn)) void fb_board_trap(uint32_t cause, uint32_t pc, uint32_t value) {
    for (;;) {
        fb_put_text("\ntrap: mcause ");
        put_hex(cause);
        fb_put_text(" mepc ");
        put_hex(pc);
        fb_put_text(" mtval ");
        put_hex(value);
        fb_put_text("\nFB-END FAIL\n");
        wait_seconds(3);
    }
}

// Stack protector failure (runtime.c).
__attribute__((noreturn)) void fb_platform_fail(void) {
    fb_board_trap(0xFFFFFFFFu, (uint32_t)(uintptr_t)__builtin_return_address(0), 0);
}
