#ifndef NATIVE_WINDOWS_H
#define NATIVE_WINDOWS_H

typedef void (*BridgeProc)(void);

/* Each entry point supplies the exact function types for its ABI. */
extern BridgeProc ppn_call_pv;
extern BridgeProc ppn_get_sv;
extern BridgeProc ppn_sv_2pv_flags;
extern BridgeProc ppn_sv_setpvn;
#endif
