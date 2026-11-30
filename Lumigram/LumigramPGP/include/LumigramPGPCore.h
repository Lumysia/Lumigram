#ifndef LUMIGRAM_PGP_CORE_H
#define LUMIGRAM_PGP_CORE_H

#include <stddef.h>
#include <stdint.h>

// The Rust core in rust/src/lib.rs. A request is a JSON object with an "op"; the response is {"ok": ...} or
// {"error": {"code", "detail"}}. Every returned buffer must be passed to lumigram_pgp_free once (it is wiped).
typedef struct {
    uint8_t *ptr;
    size_t len;
} LumigramPGPBuffer;

LumigramPGPBuffer lumigram_pgp_call(const uint8_t *request, size_t length);
void lumigram_pgp_free(LumigramPGPBuffer buffer);

#endif
