#include <stddef.h>
#include "wipe.h"

/* Build the four entry points separately. No interpreter structures are
 * dereferenced. This still assumes Perl's XSUB and callback conventions. */
#ifdef MULTI
struct interpreter;
#define CTX struct interpreter *interp,
#define ARG interp,
#else
#define CTX
#define ARG
#endif
#ifdef WIDE
typedef ptrdiff_t Count;
#else
typedef int Count;
#endif

typedef size_t (*Transform)(const unsigned char *, size_t, unsigned char *, size_t);
_Static_assert(sizeof(Transform) == 8, "Expected a 64-bit function pointer");

typedef struct sv SV;
typedef struct cv CV;
enum { G_VOID = 1, G_DISCARD = 4 };
#ifdef _WIN32
#include "win-api.h"
#define Perl_call_pv ((Count (*)(CTX const char *, int))ppn_call_pv)
#define Perl_get_sv ((SV *(*)(CTX const char *, int))ppn_get_sv)
#define Perl_sv_2pv_flags ((char *(*)(CTX SV *, size_t *, unsigned))ppn_sv_2pv_flags)
#define Perl_sv_setpvn ((void (*)(CTX SV *, const char *, size_t))ppn_sv_setpvn)
#define EXPORT __declspec(dllexport)
#else
#define EXPORT __attribute__((visibility("default")))
extern Count Perl_call_pv(CTX const char *, int);
extern SV *Perl_get_sv(CTX const char *, int);
extern char *Perl_sv_2pv_flags(CTX SV *, size_t *, unsigned);
extern void Perl_sv_setpvn(CTX SV *, const char *, size_t);
#endif

#define PACKAGE "Perl::Pure::Native::"

EXPORT void ENTRY(CTX CV *cv)
{
    (void)cv;
    /* Reuse the incoming mark and arguments. The callback consumes them
     * and returns no stack values, even when the operation fails. */
    Perl_call_pv(ARG PACKAGE "_collect", G_VOID | G_DISCARD);
    /* Only the binding supplies the address. Input bytes are independent. */
    SV *binding = Perl_get_sv(ARG PACKAGE "binding", 0);
    if (!binding) return;
    size_t size;
    const char *address = Perl_sv_2pv_flags(ARG binding, &size, 0);
    Transform transform;
    if (!address || size != sizeof transform) return;
    __builtin_memcpy(&transform, address, sizeof transform);
    if (!transform) return;

    SV *input = Perl_get_sv(ARG PACKAGE "input", 0);
    SV *output = Perl_get_sv(ARG PACKAGE "output", 0);
    if (!input || !output) return;

    size_t len;
    const unsigned char *in = (const unsigned char *)Perl_sv_2pv_flags(ARG input, &len, 0);
    if (!in) return;
    unsigned char buf[OUTPUT_CAPACITY];
    size_t n = transform(in, len, buf, sizeof buf);
    if (n <= sizeof buf) Perl_sv_setpvn(ARG output, (const char *)buf, n);
    native_wipe(buf, sizeof buf);
}
