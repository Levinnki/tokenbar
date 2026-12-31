#include <stddef.h>
typedef void (*TokenLine)(void *, const unsigned char *, size_t);
int readTokenLines(const char *path, int compressed, void *context, TokenLine callback);
