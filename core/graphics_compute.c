#include "vex.h"
#include "core/graphics_compute_internal.h"
#include "nio/graphvex_memory.h"

#include <errno.h>
#include <string.h>
#include <time.h>

;;DEFINITION
/**
 * ============================================================================
 * DEFINITION: GraphicsCompute (graphvex/api/core/graphics_compute.c)
 * ============================================================================
 * Universal GPU+CPU execution and synchronization unit owned by graphvex/api.
 * Pairs one vfn (GPU command buffer), one optional CPU fn completion callback,
 * one bounded GPU-to-CPU fence, and one 64-bit monotonic GPU-to-GPU timeline
 * semaphore counter backed by the owning vthread's GPU lane (MTLCommandQueue
 * + MTLSharedEvent on Metal).
 * ============================================================================
 */

;;OVERVIEW
/**
 * ============================================================================
 * CLASS: GraphicsCompute (core/graphics_compute.c)
 * ============================================================================
 * Universal execution unit combining vfn + fn + fence + timeline semaphore.
 *
 * --FIELDS-------------------------------
 * private  vthread               lane           borrows vthread, 1:1
 * private  vfn                   gpuFn          owns vfn command buffer, 1:1
 * private  GraphicsComputeHostFn hostFn         optional CPU completion fn
 * private  any                   hostUserdata   borrowed callback context
 * private  pthread_mutex_t       fenceMutex     guards GPU-to-CPU fence wait
 * private  pthread_cond_t        fenceCond      signals fence completion
 * private  _Atomic u64           semaphoreValue monotonic timeline counter
 * private  _Atomic u64           completedValue highest GPU-completed counter
 * private  _Atomic bool          fenceSignaled  true when fence is signaled
 * private  _Atomic bool          lastOk         result of last GPU execution
 * private  SecureHandle          selfHandle     sandcastles allocation handle
 *
 * --CONSTRUCTORS-------------------------
 * public   GraphicsCompute_1 / _3               creates execution unit on lane
 *
 * --FUNCTIONS----------------------------
 * public   GraphicsCompute_destroy              waits bounded, frees vfn + state
 * public   GraphicsCompute_execute              commits vfn on lane queue async
 * public   GraphicsCompute_waitFence            bounded GPU-to-CPU fence wait
 * public   GraphicsCompute_waitSemaphore        GPU-to-GPU timeline wait on lane
 * private  gcOnGpuCompleted                     Metal/driver completion bridge
 *
 * --GETTERS------------------------------
 * public   GraphicsCompute_vfn / lane / semaphore / isFenceSignaled / lastOk
 *
 * --SETTERS------------------------------
 * public   GraphicsCompute_setHostFn
 * ============================================================================
 */

;;GETTER
static vthread gcLaneField(const GraphicsCompute *self)
{
    if (!self)
        return nullptr;

    return (*self).lane;
}

;;SETTER
static fn gcSetLaneField(GraphicsCompute *self, vthread lane)
{
    if (!self)
        return;

    (*self).lane = lane;
}

;;GETTER
static vfn gcVfnField(const GraphicsCompute *self)
{
    if (!self)
        return nullptr;

    return (*self).gpuFn;
}

;;SETTER
static fn gcSetVfnField(GraphicsCompute *self, vfn gpuFn)
{
    if (!self)
        return;

    (*self).gpuFn = gpuFn;
}

;;GETTER
static GraphicsComputeHostFn gcHostFnField(const GraphicsCompute *self)
{
    if (!self)
        return nullptr;

    return (*self).hostFn;
}

;;GETTER
static any gcHostUdField(const GraphicsCompute *self)
{
    if (!self)
        return nullptr;

    return (*self).hostUserdata;
}

;;SETTER
static fn gcSetHostFields(GraphicsCompute *self, GraphicsComputeHostFn hostFn, any ud)
{
    if (!self)
        return;

    (*self).hostFn = hostFn;
    (*self).hostUserdata = ud;
}

;;GETTER
static pthread_mutex_t *gcFenceMutexPtr(GraphicsCompute *self)
{
    return &(*self).fenceMutex;
}

;;GETTER
static pthread_cond_t *gcFenceCondPtr(GraphicsCompute *self)
{
    return &(*self).fenceCond;
}

;;GETTER
static _Atomic u64 *gcSemaphoreAtomPtr(GraphicsCompute *self)
{
    return &(*self).semaphoreValue;
}

;;GETTER
static _Atomic u64 *gcCompletedAtomPtr(GraphicsCompute *self)
{
    return &(*self).completedValue;
}

;;GETTER
static _Atomic bool *gcFenceSignaledAtomPtr(GraphicsCompute *self)
{
    return &(*self).fenceSignaled;
}

;;GETTER
static _Atomic bool *gcLastOkAtomPtr(GraphicsCompute *self)
{
    return &(*self).lastOk;
}

;;GETTER
static SecureHandle gcSelfHandleField(const GraphicsCompute *self)
{
    if (!self)
        return SecureHandle_zero();

    return (*self).selfHandle;
}

;;SETTER
static fn gcSetSelfHandleField(GraphicsCompute *self, SecureHandle h)
{
    if (!self)
        return;

    (*self).selfHandle = h;
}

static fn gcOnGpuCompleted(any userdata, bool ok)
{
    GraphicsCompute *self = (GraphicsCompute*) userdata;
    if (!self)
        return;

    u64 curSem = atomic_load_explicit(gcSemaphoreAtomPtr(self), memory_order_acquire);
    atomic_store_explicit(gcLastOkAtomPtr(self), ok, memory_order_release);
    atomic_store_explicit(gcCompletedAtomPtr(self), curSem, memory_order_release);

    pthread_mutex_t *mtx = gcFenceMutexPtr(self);
    pthread_mutex_lock(mtx);
    atomic_store_explicit(gcFenceSignaledAtomPtr(self), true, memory_order_release);
    pthread_cond_broadcast(gcFenceCondPtr(self));
    pthread_mutex_unlock(mtx);

    GraphicsComputeHostFn hostFn = gcHostFnField(self);
    if (hostFn)
        hostFn(self, ok, gcHostUdField(self));
}

;;CONSTRUCTOR
GraphicsCompute *GraphicsCompute_3(vthread lane, GraphicsComputeHostFn hostFn, any userdata)
{
    if (!lane)
        return nullptr;

    SecureMemoryArena *sa = Graphvex_secureArena();
    if (!sa)
        return nullptr;

    SecureHandle selfHandle = SecureMemoryArena_alloc(sa, 0u, sizeof(GraphicsCompute));
    if (!SecureHandle_isValid(selfHandle))
        return nullptr;

    GraphicsCompute *gc = (GraphicsCompute*) SecureMemoryArena_resolve(sa, selfHandle);
    if (!gc) {
        (discard) SecureMemoryArena_free(sa, selfHandle);
        return nullptr;
    }
    memset(gc, 0, sizeof(GraphicsCompute));
    gcSetSelfHandleField(gc, selfHandle);

    vfn gpuFn = vfn_1(lane);
    if (!gpuFn) {
        (discard) SecureMemoryArena_free(sa, selfHandle);
        return nullptr;
    }

    gcSetLaneField(gc, lane);
    gcSetVfnField(gc, gpuFn);
    gcSetHostFields(gc, hostFn, userdata);
    pthread_mutex_init(gcFenceMutexPtr(gc), nullptr);
    pthread_cond_init(gcFenceCondPtr(gc), nullptr);
    atomic_store_explicit(gcSemaphoreAtomPtr(gc), 0u, memory_order_relaxed);
    atomic_store_explicit(gcCompletedAtomPtr(gc), 0u, memory_order_relaxed);
    atomic_store_explicit(gcFenceSignaledAtomPtr(gc), true, memory_order_release);
    atomic_store_explicit(gcLastOkAtomPtr(gc), true, memory_order_release);
    return gc;
}

;;CONSTRUCTOR
GraphicsCompute *GraphicsCompute_1(vthread lane)
{
    return GraphicsCompute_3(lane, nullptr, nullptr);
}

;;DECONSTRUCT
fn GraphicsCompute_destroy(GraphicsCompute *self)
{
    if (!self)
        return;

    (discard) GraphicsCompute_waitFence(self, 250u);
    vfn gpuFn = gcVfnField(self);
    gcSetVfnField(self, nullptr);
    if (gpuFn)
        vfn_destroy(gpuFn);

    pthread_cond_destroy(gcFenceCondPtr(self));
    pthread_mutex_destroy(gcFenceMutexPtr(self));

    SecureHandle selfHandle = gcSelfHandleField(self);
    SecureMemoryArena *sa = Graphvex_secureArena();
    if (sa && SecureHandle_isValid(selfHandle))
        (discard) SecureMemoryArena_free(sa, selfHandle);
}

vfn GraphicsCompute_vfn(GraphicsCompute *self)
{
    return gcVfnField(self);
}

vthread GraphicsCompute_lane(const GraphicsCompute *self)
{
    return gcLaneField(self);
}

fn GraphicsCompute_setHostFn(GraphicsCompute *self, GraphicsComputeHostFn hostFn, any userdata)
{
    gcSetHostFields(self, hostFn, userdata);
}

u64 GraphicsCompute_execute(GraphicsCompute *self)
{
    if (!self)
        return 0u;

    vthread lane = gcLaneField(self);
    vfn gpuFn = gcVfnField(self);
    Graphics *g = vthread_graphics(lane);
    if (!lane || !gpuFn || !g)
        return 0u;

    u32 count = vfn_commandCount(gpuFn);
    const GraphicsCommand *cmds = vfn_commands(gpuFn);
    u64 ticket = atomic_fetch_add_explicit(gcSemaphoreAtomPtr(self), 1u, memory_order_acq_rel) + 1u;

    pthread_mutex_t *mtx = gcFenceMutexPtr(self);
    pthread_mutex_lock(mtx);
    atomic_store_explicit(gcFenceSignaledAtomPtr(self), false, memory_order_release);
    pthread_mutex_unlock(mtx);

    any gpuLane = vthread_gpuLane(lane);
    bool submitted = Graphics_submitOnLane(g, gpuLane, cmds, count, ticket, gcOnGpuCompleted, self);
    vfn_reset(gpuFn);

    if (!submitted) {
        gcOnGpuCompleted(self, false);
        return 0u;
    }

    return ticket;
}

bool GraphicsCompute_waitFence(GraphicsCompute *self, u32 timeoutMs)
{
    if (!self)
        return false;

    if (atomic_load_explicit(gcFenceSignaledAtomPtr(self), memory_order_acquire))
        return true;

    pthread_mutex_t *mtx = gcFenceMutexPtr(self);
    pthread_cond_t *cond = gcFenceCondPtr(self);
    pthread_mutex_lock(mtx);

    struct timespec deadline;
    clock_gettime(CLOCK_REALTIME, &deadline);
    u64 addNs = (u64) (timeoutMs > 0u ? timeoutMs : 100u) * 1000000ULL;
    u64 totalNs = (u64) deadline.tv_nsec + addNs;
    deadline.tv_sec += (timestamp) (totalNs / 1000000000ULL);
    deadline.tv_nsec = (i64) (totalNs % 1000000000ULL);

    while (!atomic_load_explicit(gcFenceSignaledAtomPtr(self), memory_order_acquire)) {
        i32 rc = pthread_cond_timedwait(cond, mtx, &deadline);
        if (rc == ETIMEDOUT)
            break;
    }

    bool done = atomic_load_explicit(gcFenceSignaledAtomPtr(self), memory_order_acquire);
    pthread_mutex_unlock(mtx);
    return done;
}

bool GraphicsCompute_waitSemaphore(GraphicsCompute *consumer,
                                   const GraphicsCompute *producer,
                                   u64 semaphoreValue)
{
    if (!consumer || !producer || semaphoreValue == 0u)
        return false;

    vthread cLane = gcLaneField(consumer);
    vthread pLane = gcLaneField(producer);
    if (!cLane || !pLane)
        return false;

    return vthread_wait(cLane, pLane, semaphoreValue);
}

;;GETTER
u64 GraphicsCompute_semaphore(const GraphicsCompute *self)
{
    if (!self)
        return 0u;

    return atomic_load_explicit(&(*self).semaphoreValue, memory_order_acquire);
}

;;GETTER
bool GraphicsCompute_isFenceSignaled(const GraphicsCompute *self)
{
    if (!self)
        return true;

    return atomic_load_explicit(&(*self).fenceSignaled, memory_order_acquire);
}

;;GETTER
bool GraphicsCompute_lastOk(const GraphicsCompute *self)
{
    if (!self)
        return false;

    return atomic_load_explicit(&(*self).lastOk, memory_order_acquire);
}
