/* SPDX-License-Identifier: 0BSD
 * Small streaming ABI around the unmodified, pinned XZ Embedded decoder.
 * No filesystem, threads, network, process creation, or caller allocation.
 */
#include <stdint.h>
#include <stddef.h>
#ifndef _WIN32
# include <stdlib.h>
# include <string.h>
#endif
#include "xz.h"

#ifdef _WIN32
# define API
# define CALL __cdecl
/* Requested by the freestanding linker even with no TLS variables. This
 * decoder has no CRT TLS callbacks or per-thread state. */
unsigned long _tls_index;
#else
# define API __attribute__((visibility("default")))
# define CALL
#endif

static void *allocate_state(size_t bytes)
{
#ifdef _WIN32
    return HeapAlloc(GetProcessHeap(),HEAP_ZERO_MEMORY,bytes);
#else
    return calloc(1,bytes);
#endif
}
static void free_state(void *state)
{
#ifdef _WIN32
    HeapFree(GetProcessHeap(),0,state);
#else
    free(state);
#endif
}

struct iptv_xz {
    struct xz_dec *decoder;
    uint64_t input_total, output_total, input_limit, output_limit;
    int terminal;
};

static void initialize_checks(void)
{
    xz_crc32_init();
    xz_crc64_init();
}

#ifdef _WIN32
BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID reserved)
{
    (void)instance; (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) initialize_checks();
    return TRUE;
}
#else
__attribute__((constructor)) static void library_init(void) { initialize_checks(); }
#endif

API uint32_t CALL iptv_xz_abi(void) { return 1; }

API void * CALL iptv_xz_create(uint32_t dictionary_limit,
    uint64_t input_limit, uint64_t output_limit)
{
    struct iptv_xz *state;
    if (dictionary_limit < (1U << 20) || dictionary_limit > (64U << 20) ||
        input_limit == 0 || input_limit > (512ULL << 20) ||
        output_limit == 0 || output_limit > (512ULL << 20)) return NULL;
    state = (struct iptv_xz *)allocate_state(sizeof(*state));
    if (state == NULL) return NULL;
    state->decoder = xz_dec_init(XZ_DYNALLOC, dictionary_limit);
    if (state->decoder == NULL) { free_state(state); return NULL; }
    state->input_limit = input_limit;
    state->output_limit = output_limit;
    return state;
}

/* 0=more, 1=complete, negative=failed permanently. Each call has <=64KiB
 * input/output work; the caller checks cancellation/deadline between calls.
 * XZ_UNSUPPORTED_CHECK is rejected, never treated as an integrity success.
 */
API int CALL iptv_xz_step(void *opaque, const uint8_t *input, uint32_t input_size,
    uint8_t *output, uint32_t output_size, uint32_t finish,
    uint32_t *consumed, uint32_t *produced)
{
    struct iptv_xz *state = (struct iptv_xz *)opaque;
    struct xz_buf buffer;
    enum xz_ret result;
    if (consumed != NULL) *consumed = 0;
    if (produced != NULL) *produced = 0;
    if (state == NULL || consumed == NULL || produced == NULL ||
        input_size > 65536 || output_size == 0 || output_size > 65536 ||
        (input_size != 0 && input == NULL) || output == NULL || finish > 1) return -1;
    if (state->terminal != 0) return state->terminal;
    if ((uint64_t)input_size > state->input_limit - state->input_total)
        return state->terminal = -2;
    memset(&buffer, 0, sizeof(buffer));
    buffer.in = input;
    buffer.in_size = input_size;
    buffer.out = output;
    buffer.out_size = output_size;
    result = xz_dec_catrun(state->decoder, &buffer, finish != 0);
    *consumed = (uint32_t)buffer.in_pos;
    *produced = (uint32_t)buffer.out_pos;
    state->input_total += buffer.in_pos;
    if ((uint64_t)buffer.out_pos > state->output_limit - state->output_total)
        return state->terminal = -3;
    state->output_total += buffer.out_pos;
    if (result == XZ_STREAM_END) return state->terminal = 1;
    if (result != XZ_OK) return state->terminal = -(10 + (int)result);
    return 0;
}

API void CALL iptv_xz_destroy(void *opaque)
{
    struct iptv_xz *state = (struct iptv_xz *)opaque;
    if (state == NULL) return;
    xz_dec_end(state->decoder);
    memset(state, 0, sizeof(*state));
    free_state(state);
}
