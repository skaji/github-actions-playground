#include <stdint.h>
#include <stddef.h>

/* Reverse a byte string, including embedded NULs. */
size_t reverse(const unsigned char *in, size_t len, unsigned char *out, size_t capacity)
{
    if (len > capacity) return SIZE_MAX;
    for (size_t i = 0; i < len; i++) out[i] = in[len - i - 1];
    return len;
}
