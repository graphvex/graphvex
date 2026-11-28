#ifndef GRAPHVEX_CORE_VTHREAD_INTERNAL_H
#define GRAPHVEX_CORE_VTHREAD_INTERNAL_H

#include "core/vthread.h"
#include "sandcastles/nio/nio.h"
#include <pthread.h>

enum {
    VTHREAD_QUEUE_CAP = 256u,
    VTHREAD_NAME_CAP  = 64u
};

/**
 * Single queued task executed on a vthread's CPU worker + GPU lane.
 *
 * VThreadTaskFn taskFn - callback executed on the vthread worker
 * any userdata         - caller-owned context pointer
 */
typedef struct VThreadTask {
    VThreadTaskFn taskFn;
    any userdata;
} VThreadTask;

/**
 * Backing state for an opaque lowercase vthread pointer handle.
 *
 * Graphics *graphics        - borrowed shared Graphics device/shader owner
 * any gpuLane               - owned backend GPU lane (MTLCommandQueue + MTLSharedEvent)
 * thread worker             - OS CPU worker thread handle
 * pthread_mutex_t mutex     - guards task queue and drain condition
 * pthread_cond_t wakeCond   - wakes worker from 0% CPU idle park
 * pthread_cond_t drainCond  - signals vthread_flush callers when idle
 * VThreadTask queue[]       - bounded ring buffer of pending tasks
 * u32 head                  - ring consumer index
 * u32 tail                  - ring producer index
 * u32 count                 - pending queued task count
 * u32 inFlight              - number of tasks currently executing
 * _Atomic u64 fenceValue    - monotonic GPU/CPU timeline fence counter
 * VThreadRole role          - owning GPU subsystem role
 * utf8 name[]               - human-readable debug label
 * SecureHandle selfHandle   - sandcastles backing allocation handle
 * bool running              - true while CPU worker is alive
 * bool stopRequested        - true when teardown is requested
 */
struct VThreadState {
    Graphics *graphics;
    any gpuLane;
    thread worker;
    pthread_mutex_t mutex;
    pthread_cond_t wakeCond;
    pthread_cond_t drainCond;
    VThreadTask queue[VTHREAD_QUEUE_CAP];
    u32 head;
    u32 tail;
    u32 count;
    u32 inFlight;
    _Atomic u64 fenceValue;
    VThreadRole role;
    utf8 name[VTHREAD_NAME_CAP];
    SecureHandle selfHandle;
    bool running;
    bool stopRequested;
};

any VThreadLane_open(Graphics *g, string name);
fn VThreadLane_destroy(any lane);
bool VThreadLane_signal(any lane, u64 value);
bool VThreadLane_wait(any consumerLane, any producerLane, u64 value);

#endif
