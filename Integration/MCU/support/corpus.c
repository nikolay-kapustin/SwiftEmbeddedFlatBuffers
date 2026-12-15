// Feeds the official fixtures to the corrupted-message corpus
// (Integration/Corpus). MCU images print one line per case and return 42
// from fb_corpus_main; the Wasm host calls fb_corpus_case itself.

#include <stdint.h>

extern uint32_t fb_corpus_run(uint32_t base, uint32_t kind, const uint8_t *original,
                              uint8_t *scratch, uint32_t count, uint32_t *out);

// Order of CorpusBase in MutationCorpus.swift.
static const uint8_t telemetry[] = {
#embed "../../../Interop/fixtures/telemetry.bin"
};
static const uint8_t telemetry_minimal[] = {
#embed "../../../Interop/fixtures/telemetry_minimal.bin"
};
static const uint8_t union_vector_mixed[] = {
#embed "../../../Interop/fixtures/union_vector_mixed.bin"
};
static const uint8_t collections_prefixed[] = {
#embed "../../../Interop/fixtures/collections_prefixed.bin"
};
static const uint8_t envelope_v2[] = {
#embed "../../../Interop/fixtures/envelope_v2.bin"
};

#define FB_BASES 6u
#define FB_KINDS 4u

static uint8_t scratch[sizeof collections_prefixed];
_Static_assert(sizeof telemetry <= sizeof scratch, "scratch");
_Static_assert(sizeof telemetry_minimal <= sizeof scratch, "scratch");
_Static_assert(sizeof union_vector_mixed <= sizeof scratch, "scratch");
_Static_assert(sizeof envelope_v2 <= sizeof scratch, "scratch");

static uint32_t values[5];

uint32_t fb_corpus_case(uint32_t base, uint32_t kind) {
    switch (base) {
    case 0: return fb_corpus_run(0, kind, telemetry, scratch, sizeof telemetry, values);
    case 1: return fb_corpus_run(1, kind, telemetry_minimal, scratch, sizeof telemetry_minimal, values);
    case 2: return fb_corpus_run(2, kind, union_vector_mixed, scratch, sizeof union_vector_mixed, values);
    case 3: return fb_corpus_run(3, kind, collections_prefixed, scratch, sizeof collections_prefixed, values);
    case 4:
    case 5: return fb_corpus_run(base, kind, envelope_v2, scratch, sizeof envelope_v2, values);  // V2, V1 schema
    default: return 0;
    }
}

// Mutants, accepted, violations, digest, expected digest of the last case.
uint32_t fb_corpus_value(uint32_t index) { return index < 5 ? values[index] : 0; }

#if !defined(__wasm__)
extern void fb_put_text(const char *);
extern void fb_put_number(uint32_t);

static void put_hex(uint32_t value) {
    char text[11] = "0x00000000";
    for (int i = 9; i >= 2; --i, value >>= 4) text[i] = "0123456789abcdef"[value & 15u];
    fb_put_text(text);
}

uint32_t fb_corpus_main(void) {
    uint32_t passed = 0;
    for (uint32_t base = 0; base < FB_BASES; ++base) {
        for (uint32_t kind = 0; kind < FB_KINDS; ++kind) {
            uint32_t ok = fb_corpus_case(base, kind);
            passed += ok;
            fb_put_text("corpus ");
            fb_put_number(base);
            fb_put_text("/");
            fb_put_number(kind);
            fb_put_text(": ");
            fb_put_number(values[0]);
            fb_put_text(" mutants, accepted ");
            fb_put_number(values[1]);
            fb_put_text(", violations ");
            fb_put_number(values[2]);
            fb_put_text(", digest ");
            put_hex(values[3]);
            if (ok) {
                fb_put_text(" ok\n");
            } else {
                fb_put_text(" MISMATCH, host ");
                put_hex(values[4]);
                fb_put_text("\n");
            }
        }
    }
    return passed == FB_BASES * FB_KINDS ? 42u : passed;
}
#endif
