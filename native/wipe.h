#ifndef NATIVE_WIPE_H
#define NATIVE_WIPE_H

#include <stddef.h>

/* Make the zeroed memory observable to GCC and Clang, while allowing
 * the compiler to combine adjacent stores into vector instructions. */
static inline void
native_wipe(void *p, size_t n)
{
    unsigned char *bytes = p;
    for (size_t i = 0; i < n; ++i)
        bytes[i] = 0;
    __asm__ __volatile__("" : : "r"(p) : "memory");
}

#endif
