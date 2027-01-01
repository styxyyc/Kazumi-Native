#pragma once
#include <stddef.h>
#include <stdint.h>

typedef struct {
    uint8_t *bytes;
    size_t count;
    long status;
    int verified;
    int trust_error;
    int overflow;
} KZResponse;

typedef int (*KZCancelled)(void *context);

// Caller frees response.bytes even on a partial transfer.
KZResponse kz_catalog_ech(const char *url, const char *agent, const char *config,
                          const uint8_t *body, size_t length, long milliseconds,
                          KZCancelled cancelled, void *context);
