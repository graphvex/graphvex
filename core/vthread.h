#ifndef GRAPHVEX_CORE_VTHREAD_H
#define GRAPHVEX_CORE_VTHREAD_H

/**
 * core/vthread.h -- lowercase vthread handle pairing a CPU thread with a
 * dedicated GPU execution lane (MTLCommandQueue + MTLSharedEvent on Metal,
 * software atomic fence fallback when headless).
 *
 * Treated as an opaque pointer handle (like vpointer) and used exclusively by
 * GPU-capable subsystems: samplerate, meld, datamosh, ramon, collage, darling.
 * Multiple vthreads share the parent Graphics device and shader registry while
 * encoding and submitting GPU work concurrently with GPU-side fence handoffs.
 */

#include "vex.h"
#include "core/graphics.h"

;;CLASSNAME("VThreadRole")

typedef enum VThreadRole {
    VTHREAD_ROLE_NONE       = 0u,
    VTHREAD_ROLE_SAMPLERATE = 1u,
    VTHREAD_ROLE_MELD       = 2u,
    VTHREAD_ROLE_DATAMOSH   = 3u,
    VTHREAD_ROLE_RAMON      = 4u,
    VTHREAD_ROLE_COLLAGE    = 5u,
    VTHREAD_ROLE_DARLING    = 6u
} VThreadRole;

typedef struct VThreadState *vthread;
typedef fn (*VThreadTaskFn)(vthread self, any userdata);

vthread vthread_2(Graphics *g, VThreadRole role);
vthread vthread_3(Graphics *g, VThreadRole role, string name);
#define vthread(...) CONSTRUCTOR_DISPATCH(vthread, __VA_ARGS__)
fn vthread_destroy(vthread vt);

bool vthread_submit(vthread vt, VThreadTaskFn taskFn, any userdata);
bool vthread_flush(vthread vt, u32 timeoutMs);

u64 vthread_signal(vthread vt);
bool vthread_wait(vthread consumer, vthread producer, u64 fenceValue);
u64 vthread_fenceValue(vthread vt);

Graphics *vthread_graphics(vthread vt);
any vthread_gpuLane(vthread vt);
VThreadRole vthread_role(vthread vt);
string vthread_roleName(VThreadRole role);
string vthread_name(vthread vt);
bool vthread_isRunning(vthread vt);
bool vthread_hasGpuLane(vthread vt);
u32 vthread_pendingCount(vthread vt);

#endif
