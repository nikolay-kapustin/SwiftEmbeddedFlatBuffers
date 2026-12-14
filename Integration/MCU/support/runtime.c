// Minimal freestanding support for the probe images: memory primitives the
// compiler may emit calls to, and stack protection. No allocator is provided
// on purpose: a reference to malloc/free fails the link.

#include <stddef.h>
#include <stdint.h>

void *memset(void *dst, int value, size_t count) {
    unsigned char *d = dst;
    while (count--) *d++ = (unsigned char)value;
    return dst;
}

void *memcpy(void *restrict dst, const void *restrict src, size_t count) {
    unsigned char *d = dst;
    const unsigned char *s = src;
    while (count--) *d++ = *s++;
    return dst;
}

void *memmove(void *dst, const void *src, size_t count) {
    unsigned char *d = dst;
    const unsigned char *s = src;
    if (d < s) {
        while (count--) *d++ = *s++;
    } else {
        d += count;
        s += count;
        while (count--) *--d = *--s;
    }
    return dst;
}

int memcmp(const void *a, const void *b, size_t count) {
    const unsigned char *x = a, *y = b;
    for (; count; --count, ++x, ++y) {
        if (*x != *y) return *x < *y ? -1 : 1;
    }
    return 0;
}

// Stack protector: a fixed canary is enough for a test image; a product
// image should seed it from a hardware source before the first Swift call.
uintptr_t __stack_chk_guard = (uintptr_t)0x595e9fbdUL;

#if defined(__wasm__)
// Wasm has no startup code: a failure traps the instance.
__attribute__((noreturn)) static void fb_platform_fail(void) { __builtin_trap(); }
#else
// Provided by the startup code: reports failure to the emulator and halts.
extern void fb_platform_fail(void) __attribute__((noreturn));
#endif

__attribute__((noreturn)) void __stack_chk_fail(void) { fb_platform_fail(); }
