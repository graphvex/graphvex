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
static vthread gcLaneField(GraphicsCompute self)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED) {
        vthread empty;
        empty.id = 0u;
        empty.pointer = nullptr;
        return empty;
    }

    return (*x).lane;
}

;;SETTER
static fn gcSetLaneField(GraphicsCompute self, vthread lane)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return;

    (*x).lane = lane;
}

;;GETTER
static vfn gcVfnField(GraphicsCompute self)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED) {
        vfn empty;
        empty.id = 0u;
        empty.pointer = nullptr;
        return empty;
    }

    return (*x).gpuFn;
}

;;SETTER
static fn gcSetVfnField(GraphicsCompute self, vfn gpuFn)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return;

    (*x).gpuFn = gpuFn;
}

;;GETTER
static GraphicsComputeHostFn gcHostFnField(GraphicsCompute self)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return nullptr;

    return (*x).hostFn;
}

;;GETTER
static any gcHostUdField(GraphicsCompute self)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return nullptr;

    return (*x).hostUserdata;
}

;;SETTER
static fn gcSetHostFields(GraphicsCompute self, GraphicsComputeHostFn hostFn, any ud)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return;

    (*x).hostFn = hostFn;
    (*x).hostUserdata = ud;
}

;;GETTER
static pthread_mutex_t *gcFenceMutexPtr(GraphicsCompute self)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return nullptr;

    return &(*x).fenceMutex;
}

;;GETTER
static pthread_cond_t *gcFenceCondPtr(GraphicsCompute self)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return nullptr;

    return &(*x).fenceCond;
}

;;GETTER
static u64 gcSemaphoreLoad(GraphicsCompute self)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return 0u;

    return atomic_load_explicit(&(*x).semaphoreValue, memory_order_acquire);
}

;;GETTER
static fn gcSemaphoreStore(GraphicsCompute self, u64 value)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return;

    atomic_store_explicit(&(*x).semaphoreValue, value, memory_order_relaxed);
}

;;GETTER
static u64 gcSemaphoreFetchAdd(GraphicsCompute self)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return 0u;

    return atomic_fetch_add_explicit(&(*x).semaphoreValue, 1u, memory_order_acq_rel) + 1u;
}

;;GETTER
static fn gcCompletedStore(GraphicsCompute self, u64 value, memory_order order)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return;

    atomic_store_explicit(&(*x).completedValue, value, order);
}

;;GETTER
static bool gcFenceSignaledLoad(GraphicsCompute self)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return true;

    return atomic_load_explicit(&(*x).fenceSignaled, memory_order_acquire);
}

;;GETTER
static fn gcFenceSignaledStore(GraphicsCompute self, bool value)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return;

    atomic_store_explicit(&(*x).fenceSignaled, value, memory_order_release);
}

;;GETTER
static fn gcLastOkStore(GraphicsCompute self, bool value)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return;

    atomic_store_explicit(&(*x).lastOk, value, memory_order_release);
}

static fn gcOnGpuCompleted(any userdata, bool ok)
{
    GraphicsComputeData *x = (GraphicsComputeData*) userdata;
    if (!x || x == FREED)
        return;

    GraphicsCompute self;
    self.id = TYPE_BYTE_ARRAY;
    self.pointer = x;

    u64 curSem = gcSemaphoreLoad(self);
    gcLastOkStore(self, ok);
    gcCompletedStore(self, curSem, memory_order_release);

    pthread_mutex_t *mtx = gcFenceMutexPtr(self);
    pthread_mutex_lock(mtx);
    gcFenceSignaledStore(self, true);
    pthread_cond_broadcast(gcFenceCondPtr(self));
    pthread_mutex_unlock(mtx);

    GraphicsComputeHostFn hostFn = gcHostFnField(self);
    if (hostFn)
        hostFn(self, ok, gcHostUdField(self));
}

;;CONSTRUCTOR
GraphicsCompute GraphicsCompute_3(vthread lane, GraphicsComputeHostFn hostFn, any userdata)
{
    GraphicsCompute empty;
    empty.id = 0u;
    empty.pointer = nullptr;
    if (!lane.pointer || lane.pointer == FREED)
        return empty;

    GraphicsComputeData *data = (GraphicsComputeData*) Memory_alloc(TYPE_BYTE_ARRAY, Graphvex_arena(), sizeof(GraphicsComputeData));
    if (!data)
        return empty;

    memset(data, 0, sizeof(GraphicsComputeData));
    GraphicsCompute gc;
    gc.id = TYPE_BYTE_ARRAY;
    gc.pointer = data;

    vfn gpuFn = vfn_1(lane);
    if (!gpuFn.pointer || gpuFn.pointer == FREED) {
        Object_free(gc);
        return empty;
    }

    gcSetLaneField(gc, lane);
    gcSetVfnField(gc, gpuFn);
    gcSetHostFields(gc, hostFn, userdata);
    pthread_mutex_init(gcFenceMutexPtr(gc), nullptr);
    pthread_cond_init(gcFenceCondPtr(gc), nullptr);
    gcSemaphoreStore(gc, 0u);
    gcCompletedStore(gc, 0u, memory_order_relaxed);
    gcFenceSignaledStore(gc, true);
    gcLastOkStore(gc, true);
    return gc;
}

;;CONSTRUCTOR
GraphicsCompute GraphicsCompute_1(vthread lane)
{
    return GraphicsCompute_3(lane, nullptr, nullptr);
}

;;DECONSTRUCT
fn GraphicsCompute_destroy(GraphicsCompute *self)
{
    if (!self)
        return;

    GraphicsCompute handle = *self;
    if (!handle.pointer || handle.pointer == FREED)
        return;

    (discard) GraphicsCompute_waitFence(handle, 250u);
    vfn gpuFn = gcVfnField(handle);
    vfn emptyVfn;
    emptyVfn.id = 0u;
    emptyVfn.pointer = nullptr;
    gcSetVfnField(handle, emptyVfn);
    if (gpuFn.pointer && gpuFn.pointer != FREED)
        vfn_destroy(&gpuFn);

    pthread_cond_destroy(gcFenceCondPtr(handle));
    pthread_mutex_destroy(gcFenceMutexPtr(handle));

    Object_free(*self);
}

vfn GraphicsCompute_vfn(GraphicsCompute self)
{
    return gcVfnField(self);
}

vthread GraphicsCompute_lane(GraphicsCompute self)
{
    return gcLaneField(self);
}

fn GraphicsCompute_setHostFn(GraphicsCompute self, GraphicsComputeHostFn hostFn, any userdata)
{
    gcSetHostFields(self, hostFn, userdata);
}

u64 GraphicsCompute_execute(GraphicsCompute self)
{
    if (!self.pointer || self.pointer == FREED)
        return 0u;

    vthread lane = gcLaneField(self);
    vfn gpuFn = gcVfnField(self);
    Graphics g = vthread_graphics(lane);
    if (!lane.pointer || lane.pointer == FREED ||
        !gpuFn.pointer || gpuFn.pointer == FREED ||
        !g.pointer || g.pointer == FREED)
        return 0u;

    u32 count = vfn_commandCount(gpuFn);
    const GraphicsCommand *cmds = vfn_commands(gpuFn);
    u64 ticket = gcSemaphoreFetchAdd(self);

    pthread_mutex_t *mtx = gcFenceMutexPtr(self);
    pthread_mutex_lock(mtx);
    gcFenceSignaledStore(self, false);
    pthread_mutex_unlock(mtx);

    any gpuLane = vthread_gpuLane(lane);
    bool submitted = Graphics_submitOnLane(g, gpuLane, cmds, count, ticket, gcOnGpuCompleted, self.pointer);
    vfn_reset(gpuFn);

    if (!submitted) {
        gcOnGpuCompleted(self.pointer, false);
        return 0u;
    }

    return ticket;
}

bool GraphicsCompute_waitFence(GraphicsCompute self, u32 timeoutMs)
{
    if (!self.pointer || self.pointer == FREED)
        return false;

    if (gcFenceSignaledLoad(self))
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

    while (!gcFenceSignaledLoad(self)) {
        i32 rc = pthread_cond_timedwait(cond, mtx, &deadline);
        if (rc == ETIMEDOUT)
            break;
    }

    bool done = gcFenceSignaledLoad(self);
    pthread_mutex_unlock(mtx);
    return done;
}

bool GraphicsCompute_waitSemaphore(GraphicsCompute consumer,
                                   GraphicsCompute producer,
                                   u64 semaphoreValue)
{
    if (!consumer.pointer || consumer.pointer == FREED ||
        !producer.pointer || producer.pointer == FREED ||
        semaphoreValue == 0u)
        return false;

    vthread cLane = gcLaneField(consumer);
    vthread pLane = gcLaneField(producer);
    if (!cLane.pointer || cLane.pointer == FREED ||
        !pLane.pointer || pLane.pointer == FREED)
        return false;

    return vthread_wait(cLane, pLane, semaphoreValue);
}

;;GETTER
u64 GraphicsCompute_semaphore(GraphicsCompute self)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return 0u;

    return atomic_load_explicit(&(*x).semaphoreValue, memory_order_acquire);
}

;;GETTER
bool GraphicsCompute_isFenceSignaled(GraphicsCompute self)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return true;

    return atomic_load_explicit(&(*x).fenceSignaled, memory_order_acquire);
}

;;GETTER
bool GraphicsCompute_lastOk(GraphicsCompute self)
{
    GraphicsComputeData *x = self.pointer;

    if (!x || x == FREED)
        return false;

    return atomic_load_explicit(&(*x).lastOk, memory_order_acquire);
}
