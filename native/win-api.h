#ifndef NATIVE_WINDOWS_H
#define NATIVE_WINDOWS_H
#define WIN32_LEAN_AND_MEAN
#include <windows.h>

/* Each entry point supplies the exact function types for its ABI. */
extern FARPROC ppn_call_pv;
extern FARPROC ppn_get_sv;
extern FARPROC ppn_sv_2pv_flags;
extern FARPROC ppn_sv_setpvn;
#endif
