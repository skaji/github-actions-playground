#include <stddef.h>
#include <stdint.h>

size_t identity(const unsigned char *in, size_t len, unsigned char *out, size_t capacity)
{
    if (len > capacity) return SIZE_MAX;
    for (size_t i = 0; i < len; i++) out[i] = in[i];
    return len;
}
