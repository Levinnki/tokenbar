#include "LogReader.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "zstd.h"

// Keep bounded memory even when a rollout contains multi-megabyte tool outputs.
// Swift validates the top-level event and the nested type after this cheap filter.
static void lines(const unsigned char *p, size_t n, unsigned char *line, size_t *used,
                  void *context, TokenLine callback) {
    const size_t limit = 65536;
    while (n) {
        const unsigned char *end = memchr(p, '\n', n);
        size_t size = end ? (size_t)(end - p) : n;
        if (*used <= limit && size <= limit - *used) {
            memcpy(line + *used, p, size);
            *used += size;
        } else {
            *used = limit + 1;
        }
        if (!end) break;
        if (*used <= limit && memmem(line, *used, "\"token_count\"", 13))
            callback(context, line, *used);
        *used = 0;
        n -= size + 1;
        p = end + 1;
    }
}

int readTokenLines(const char *path, int compressed, void *context, TokenLine callback) {
    FILE *file = fopen(path, "rb");
    if (!file) return 0;
    int success = 0;
    const size_t block = 131072;
    unsigned char *area = malloc(block * 3);
    ZSTD_DStream *stream = compressed ? ZSTD_createDStream() : NULL;
    if (!area || (compressed && (!stream || ZSTD_isError(ZSTD_initDStream(stream))))) goto finish;
    size_t used = 0, length = 0, remaining = compressed;
    while ((length = fread(area, 1, block, file))) {
        if (!compressed) {
            lines(area, length, area + 2*block, &used, context, callback);
            continue;
        }
        ZSTD_inBuffer in = {area, length, 0};
        while (in.pos < in.size) {
            ZSTD_outBuffer out = {area + block, block, 0};
            remaining = ZSTD_decompressStream(stream, &out, &in);
            if (ZSTD_isError(remaining)) goto finish;
            lines(out.dst, out.pos, area + 2*block, &used, context, callback);
        }
    }
    if (used) lines((const unsigned char *)"\n", 1, area + 2*block, &used, context, callback);
    success = !ferror(file) && remaining == 0;
finish:
    if (stream) ZSTD_freeDStream(stream);
    free(area);
    fclose(file);
    return success;
}
