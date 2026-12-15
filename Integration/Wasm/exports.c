// The Wasm ↔ JS boundary of the exchange module (specification §4.6): one
// static range of linear memory, published by address and capacity. JS never
// passes a pointer, only lengths and case numbers; all values are 32-bit.
//
// A result (fb_result_ptr, fb_result_len) lives until the next fb_encode,
// fb_verify or fb_check call or until JS writes to the range. Any failure
// leaves the result length at 0.

#include <stdint.h>

#define FB_CAPACITY 2048u

// Integration/Wasm/Exports.swift
extern uint32_t fb_swift_encode(uint32_t which, uint8_t *storage, uint32_t capacity, uint32_t *count);
extern uint32_t fb_swift_verify(uint32_t which, const uint8_t *bytes, uint32_t count);
extern uint32_t fb_swift_check(uint32_t which, const uint8_t *bytes, uint32_t count);

#define FB_OUT_OF_BOUNDS 1u   // FlatBufferError.outOfBounds

static _Alignas(16) uint8_t buffer[FB_CAPACITY];
static uint32_t result_start, result_count;

uint32_t fb_buffer_ptr(void) { return (uint32_t)(uintptr_t)buffer; }
uint32_t fb_capacity(void) { return FB_CAPACITY; }
uint32_t fb_result_ptr(void) { return (uint32_t)(uintptr_t)buffer + result_start; }
uint32_t fb_result_len(void) { return result_count; }

// Encodes message `which` into at most `limit` bytes. The writer works at
// the end of the range, so the frame starts aligned whatever the limit is.
uint32_t fb_encode(uint32_t which, uint32_t limit) {
    result_start = result_count = 0;
    if (limit > FB_CAPACITY) return FB_OUT_OF_BOUNDS;
    uint32_t count = 0;
    uint32_t status = fb_swift_encode(which, buffer + (FB_CAPACITY - limit), limit, &count);
    if (status != 0) return status;
    result_start = FB_CAPACITY - count;
    result_count = count;
    return 0;
}

// Full verification of the first `len` bytes of the range with the schema,
// version and framing of message `which`.
uint32_t fb_verify(uint32_t which, uint32_t len) {
    result_start = result_count = 0;
    if (len > FB_CAPACITY) return FB_OUT_OF_BOUNDS;
    return fb_swift_verify(which, buffer, len);
}

// Test only: compares every value of message `which` in the first `len`
// bytes. 0 = equal, 1...20 = error code, 100 and above = number of the check.
uint32_t fb_check(uint32_t which, uint32_t len) {
    result_start = result_count = 0;
    if (len > FB_CAPACITY) return FB_OUT_OF_BOUNDS;
    return fb_swift_check(which, buffer, len);
}
