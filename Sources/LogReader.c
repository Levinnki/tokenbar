#include "LogReader.h"
#include <stdio.h>
#include <ctype.h>
#include <stdlib.h>
#include <string.h>
#include "zstd.h"

#define MAX_LINE (1024u * 1024u)

typedef struct {
    size_t used, start;
    int compact, quoted, escaped, digits, skip, invalid;
} LineState;

// Large Claude replies and Codex instructions can be megabytes long, with
// counters after the text. Keep the surrounding JSON, replacing very long
// strings with "". Track escapes even when a string spans input blocks.
// The first pass can read and compact the existing prefix in place.
static void compactStrings(LineState *s, unsigned char *line, const unsigned char *p, size_t n) {
    for (size_t i = 0; i < n && !s->invalid; i++) {
        unsigned char c = p[i];
        if (s->quoted) {
            // Reject malformed escapes/control bytes even inside omitted text.
            if (c < 0x20 || (s->digits && !isxdigit(c)) ||
                (s->escaped && !strchr("\"\\/bfnrtu", c))) {
                s->invalid = 1;
                return;
            }
            if (s->digits) s->digits--;
            if (s->escaped && c == 'u') s->digits = 4;
            if (!s->escaped && c == '"') {
                s->quoted = s->skip = 0;
            } else {
                s->escaped = !s->escaped && c == '\\';
                if (s->used - s->start >= 2048) {
                    s->used = s->start;
                    s->skip = 1;
                }
                if (s->skip) continue;
            }
        } else if (c == '"') {
            s->quoted = 1;
            s->start = s->used + 1;
        }
        if (s->used < MAX_LINE) line[s->used++] = c;
        else s->invalid = 1;
    }
}

static void lines(const unsigned char *p, size_t n, unsigned char *line, LineState *s,
                  void *context, TokenLine callback) {
    while (n) {
        const unsigned char *end = memchr(p, '\n', n);
        size_t size = end ? (size_t)(end - p) : n;
        if (!s->compact && s->used + size <= 65536) {
            memcpy(line + s->used, p, size);
            s->used += size;
        } else {
            if (!s->compact) {
                size_t prefix = s->used;
                s->used = 0;
                s->compact = 1;
                compactStrings(s, line, line, prefix);
            }
            compactStrings(s, line, p, size);
        }
        if (!end) break;
        // Swift validates event type and shape before counting.
#define HAS(text) memmem(line, s->used, text, sizeof(text) - 1)
        if (!s->invalid && (HAS("\"token_count\"") || HAS("\"turn_context\"") ||
                             HAS("\"session_meta\"") || HAS("\"usage\"")))
            callback(context, line, s->used);
#undef HAS
        *s = (LineState){0};
        n -= size + 1;
        p = end + 1;
    }
}

int readTokenLines(const char *path, int compressed, void *context, TokenLine callback) {
    FILE *file = fopen(path, "rb");
    if (!file) return 0;
    int success = 0;
    const size_t block = 131072;
    unsigned char *area = malloc(block * 2 + MAX_LINE);
    ZSTD_DStream *stream = compressed ? ZSTD_createDStream() : NULL;
    if (!area || (compressed && (!stream || ZSTD_isError(ZSTD_initDStream(stream))))) goto finish;
    LineState state = {0};
    size_t length = 0, remaining = compressed;
    while ((length = fread(area, 1, block, file))) {
        if (!compressed) {
            lines(area, length, area + 2*block, &state, context, callback);
            continue;
        }
        ZSTD_inBuffer in = {area, length, 0};
        while (in.pos < in.size) {
            ZSTD_outBuffer out = {area + block, block, 0};
            remaining = ZSTD_decompressStream(stream, &out, &in);
            if (ZSTD_isError(remaining)) goto finish;
            lines(out.dst, out.pos, area + 2*block, &state, context, callback);
        }
    }
    if (state.used || state.compact) lines((const unsigned char *)"\n", 1, area + 2*block, &state, context, callback);
    success = !ferror(file) && remaining == 0;
finish:
    if (stream) ZSTD_freeDStream(stream);
    free(area);
    fclose(file);
    return success;
}
