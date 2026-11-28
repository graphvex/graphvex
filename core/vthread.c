#include "vex.h"
#include "core/vthread_internal.h"
#include "nio/graphvex_memory.h"
#include "re/thread/re_thread.h"

#include <errno.h>
#include <string.h>
#include <time.h>

;;DEFINITION
/**
 * ============================================================================
 * DEFINITION: vthread (graphvex/api/core/vthread.c)
 * ============================================================================
 * Paired CPU thread + GPU execution lane handle for GPU-capable subsystems
 * (samplerate, meld, datamosh, ramon, collage, darling). Allocates state from
 * Graphvex_secureArena(), parks at 0% CPU when idle, owns a dedicated backend
 * GPU command queue + timeline event while sharing the parent Graphics device
 * and shader registry, and supports zero-CPU-stall GPU fence handoffs.
 * ============================================================================
 */

;;OVERVIEW
/**
 * ============================================================================
 * CLASS: vthread (core/vthread.c)
 * ============================================================================
 * Opaque pointer handle combining a CPU worker thread and a GPU command lane.
 *
 * --CONSTRUCTORS-------------------------
 * public   vthread_2                opens a vthread for Graphics + VThreadRole
 * public   vthread_3                opens a named vthread for Graphics + role
 *
 * --FUNCTIONS----------------------------
 * public   vthread_destroy          drains, joins, releases GPU lane and state
 * public   vthread_submit           enqueues a CPU+GPU task onto the vthread
 * public   vthread_flush            bounded wait until queued tasks finish
 * public   vthread_signal           advances and signals GPU timeline fence
 * public   vthread_wait             encodes cross-lane GPU wait on producer
 * public   vthread_roleName         returns readable name for VThreadRole
 * private  vthreadWorkerMain        worker loop with 0% CPU idle parking
 *
 * --GETTERS------------------------------
 * public   vthread_graphics         returns borrowed parent Graphics
 * public   vthread_gpuLane          returns backend GPU lane pointer
 * public   vthread_role             returns VThreadRole
 * public   vthread_name             returns debug label
 * public   vthread_isRunning        true while worker is alive
 * public   vthread_hasGpuLane       true if hardware GPU lane is attached
 * public   vthread_pendingCount     returns queued + in-flight task count
 * public   vthread_fenceValue       reads latest signaled fence value
 * ============================================================================
 */

#if !defined(VEX_PLATFORM_APPLE)
any VThreadLane_open(Graphics *g, string name)
{
    (discard) g;
    (discard) name;
    return nullptr;
}

fn VThreadLane_destroy(any lane)
{
    (discard) lane;
}

bool VThreadLane_signal(any lane, u64 value)
{
    (discard) lane;
    (discard) value;
    return true;
}

bool VThreadLane_wait(any consumerLane, any producerLane, u64 value)
{
    (discard) consumerLane;
    (discard) producerLane;
    (discard) value;
    return true;
}
#endif

static fn vtCopyName(utf8 *dst, bytes cap, string src)
{
    if (!dst || cap == 0u)
        return;

    memset(dst, 0, cap);
    if (!src)
        return;

    bytes len = strlen(src);
    if (len >= cap)
        len = cap - 1u;

    memcpy(dst, src, len);
    dst[len] = 0;
}

;;GETTER
static Graphics *vtGraphicsRaw(vthread vt)
{
    return (*vt).graphics;
}

;;SETTER
static fn vtSetGraphics(vthread vt, Graphics *g)
{
    (*vt).graphics = g;
}

;;GETTER
static any vtGpuLaneRaw(vthread vt)
{
    return (*vt).gpuLane;
}

;;SETTER
static fn vtSetGpuLane(vthread vt, any lane)
{
    (*vt).gpuLane = lane;
}

;;GETTER
static thread *vtWorkerPtr(vthread vt)
{
    return &(*vt).worker;
}

;;GETTER
static pthread_mutex_t *vtMutexPtr(vthread vt)
{
    return &(*vt).mutex;
}

;;GETTER
static pthread_cond_t *vtWakeCondPtr(vthread vt)
{
    return &(*vt).wakeCond;
}

;;GETTER
static pthread_cond_t *vtDrainCondPtr(vthread vt)
{
    return &(*vt).drainCond;
}

;;GETTER
static u32 vtHeadRaw(vthread vt)
{
    return (*vt).head;
}

;;SETTER
static fn vtSetHead(vthread vt, u32 head)
{
    (*vt).head = head;
}

;;GETTER
static u32 vtTailRaw(vthread vt)
{
    return (*vt).tail;
}

;;SETTER
static fn vtSetTail(vthread vt, u32 tail)
{
    (*vt).tail = tail;
}

;;GETTER
static u32 vtCountRaw(vthread vt)
{
    return (*vt).count;
}

;;SETTER
static fn vtSetCount(vthread vt, u32 count)
{
    (*vt).count = count;
}

;;GETTER
static u32 vtInFlightRaw(vthread vt)
{
    return (*vt).inFlight;
}

;;SETTER
static fn vtSetInFlight(vthread vt, u32 inFlight)
{
    (*vt).inFlight = inFlight;
}

;;GETTER
static _Atomic u64 *vtFencePtr(vthread vt)
{
    return &(*vt).fenceValue;
}

;;GETTER
static VThreadRole vtRoleRaw(vthread vt)
{
    return (*vt).role;
}

;;SETTER
static fn vtSetRole(vthread vt, VThreadRole role)
{
    (*vt).role = role;
}

;;GETTER
static utf8 *vtNameMut(vthread vt)
{
    return (*vt).name;
}

;;GETTER
static string vtNameRaw(vthread vt)
{
    return (string) (*vt).name;
}

;;GETTER
static SecureHandle vtSelfHandleRaw(vthread vt)
{
    return (*vt).selfHandle;
}

;;SETTER
static fn vtSetSelfHandle(vthread vt, SecureHandle h)
{
    (*vt).selfHandle = h;
}

;;GETTER
static bool vtRunningRaw(vthread vt)
{
    return (*vt).running;
}

;;SETTER
static fn vtSetRunning(vthread vt, bool running)
{
    (*vt).running = running;
}

;;GETTER
static bool vtStopRequestedRaw(vthread vt)
{
    return (*vt).stopRequested;
}

;;SETTER
static fn vtSetStopRequested(vthread vt, bool stop)
{
    (*vt).stopRequested = stop;
}

;;GETTER
static VThreadTask *vtQueueMut(vthread vt)
{
    return (*vt).queue;
}

;;SETTER
static fn vtTaskSet(VThreadTask *item, VThreadTaskFn taskFn, any userdata)
{
    (*item).taskFn = taskFn;
    (*item).userdata = userdata;
}

static fn vtWriteTask(vthread vt, u32 idx, VThreadTaskFn taskFn, any userdata)
{
    VThreadTask *q = vtQueueMut(vt);
    vtTaskSet(&q[idx], taskFn, userdata);
}

;;GETTER
static VThreadTask vtReadTask(vthread vt, u32 idx)
{
    return (*vt).queue[idx];
}

;;GETTER
static VThreadTaskFn vtTaskFn(const VThreadTask *t)
{
    return (*t).taskFn;
}

;;GETTER
static any vtTaskUd(const VThreadTask *t)
{
    return (*t).userdata;
}

string vthread_roleName(VThreadRole role)
{
    switch (role) {
        case VTHREAD_ROLE_SAMPLERATE: return "samplerate";
        case VTHREAD_ROLE_MELD:       return "meld";
        case VTHREAD_ROLE_DATAMOSH:   return "datamosh";
        case VTHREAD_ROLE_RAMON:      return "ramon";
        case VTHREAD_ROLE_COLLAGE:    return "collage";
        case VTHREAD_ROLE_DARLING:    return "darling";
        default:                      return "none";
    }
}

static any vthreadWorkerMain(any arg)
{
    vthread vt = (vthread) arg;
    if (!vt)
        return nullptr;

    ThreadRegistry_setTagSelf((u32) vtRoleRaw(vt) + 100u);

    for (;;) {
        pthread_mutex_lock(vtMutexPtr(vt));
        while (vtCountRaw(vt) == 0u && !vtStopRequestedRaw(vt))
            pthread_cond_wait(vtWakeCondPtr(vt), vtMutexPtr(vt));

        if (vtCountRaw(vt) == 0u && vtStopRequestedRaw(vt)) {
            pthread_mutex_unlock(vtMutexPtr(vt));
            break;
        }

        u32 head = vtHeadRaw(vt);
        VThreadTask task = vtReadTask(vt, head);
        vtSetHead(vt, (head + 1u) % VTHREAD_QUEUE_CAP);
        vtSetCount(vt, vtCountRaw(vt) - 1u);
        vtSetInFlight(vt, vtInFlightRaw(vt) + 1u);
        pthread_mutex_unlock(vtMutexPtr(vt));

        VThreadTaskFn fnPtr = vtTaskFn(&task);
        if (fnPtr)
            fnPtr(vt, vtTaskUd(&task));

        pthread_mutex_lock(vtMutexPtr(vt));
        if (vtInFlightRaw(vt) > 0u)
            vtSetInFlight(vt, vtInFlightRaw(vt) - 1u);

        if (vtCountRaw(vt) == 0u && vtInFlightRaw(vt) == 0u)
            pthread_cond_broadcast(vtDrainCondPtr(vt));

        pthread_mutex_unlock(vtMutexPtr(vt));
    }

    ThreadRegistry_unregister();
    return nullptr;
}

;;CONSTRUCTOR
vthread vthread_3(Graphics *g, VThreadRole role, string name)
{
    SecureMemoryArena *arena = Graphvex_secureArena();
    if (!arena)
        return nullptr;

    SecureHandle handle = SecureMemoryArena_alloc(arena, 0u, sizeof(struct VThreadState));
    vthread vt = (vthread) SecureMemoryArena_resolve(arena, handle);
    if (!vt)
        return nullptr;

    memset(vt, 0, sizeof(struct VThreadState));
    vtSetSelfHandle(vt, handle);
    vtSetGraphics(vt, g);
    vtSetRole(vt, role);
    string label = (name && name[0] != '\0') ? name : vthread_roleName(role);
    vtCopyName(vtNameMut(vt), VTHREAD_NAME_CAP, label);

    pthread_mutex_init(vtMutexPtr(vt), nullptr);
    pthread_cond_init(vtWakeCondPtr(vt), nullptr);
    pthread_cond_init(vtDrainCondPtr(vt), nullptr);
    atomic_store_explicit(vtFencePtr(vt), 0u, memory_order_release);

    any lane = VThreadLane_open(g, vtNameRaw(vt));
    vtSetGpuLane(vt, lane);
    vtSetRunning(vt, true);

    if (pthread_create(vtWorkerPtr(vt), nullptr, vthreadWorkerMain, vt) != 0) {
        vtSetRunning(vt, false);
        VThreadLane_destroy(lane);
        vtSetGpuLane(vt, nullptr);
        pthread_cond_destroy(vtDrainCondPtr(vt));
        pthread_cond_destroy(vtWakeCondPtr(vt));
        pthread_mutex_destroy(vtMutexPtr(vt));
        SecureMemoryArena_free(arena, handle);
        return nullptr;
    }

    return vt;
}

;;CONSTRUCTOR
vthread vthread_2(Graphics *g, VThreadRole role)
{
    return vthread_3(g, role, vthread_roleName(role));
}

;;DECONSTRUCT
fn vthread_destroy(vthread vt)
{
    if (!vt)
        return;

    pthread_mutex_lock(vtMutexPtr(vt));
    bool wasRunning = vtRunningRaw(vt);
    vtSetStopRequested(vt, true);
    pthread_cond_broadcast(vtWakeCondPtr(vt));
    pthread_cond_broadcast(vtDrainCondPtr(vt));
    pthread_mutex_unlock(vtMutexPtr(vt));

    if (wasRunning)
        pthread_join(*vtWorkerPtr(vt), nullptr);

    vtSetRunning(vt, false);
    VThreadLane_destroy(vtGpuLaneRaw(vt));
    vtSetGpuLane(vt, nullptr);
    pthread_cond_destroy(vtDrainCondPtr(vt));
    pthread_cond_destroy(vtWakeCondPtr(vt));
    pthread_mutex_destroy(vtMutexPtr(vt));

    SecureHandle handle = vtSelfHandleRaw(vt);
    SecureMemoryArena *arena = Graphvex_secureArena();
    if (arena)
        SecureMemoryArena_free(arena, handle);
}

bool vthread_submit(vthread vt, VThreadTaskFn taskFn, any userdata)
{
    if (!vt || !taskFn)
        return false;

    pthread_mutex_lock(vtMutexPtr(vt));
    if (!vtRunningRaw(vt) || vtStopRequestedRaw(vt) || vtCountRaw(vt) >= VTHREAD_QUEUE_CAP) {
        pthread_mutex_unlock(vtMutexPtr(vt));
        return false;
    }

    u32 tail = vtTailRaw(vt);
    vtWriteTask(vt, tail, taskFn, userdata);
    vtSetTail(vt, (tail + 1u) % VTHREAD_QUEUE_CAP);
    vtSetCount(vt, vtCountRaw(vt) + 1u);
    pthread_cond_signal(vtWakeCondPtr(vt));
    pthread_mutex_unlock(vtMutexPtr(vt));
    return true;
}

bool vthread_flush(vthread vt, u32 timeoutMs)
{
    if (!vt)
        return false;

    u32 clamped = timeoutMs == 0u ? 100u : timeoutMs;
    if (clamped > 5000u)
        clamped = 5000u;

    struct timespec deadline;
    clock_gettime(CLOCK_REALTIME, &deadline);
    u64 addNs = (u64) clamped * 1000000ULL;
    u64 totalNs = (u64) deadline.tv_nsec + addNs;
    deadline.tv_sec += (i64) (totalNs / 1000000000ULL);
    deadline.tv_nsec = (i64) (totalNs % 1000000000ULL);

    pthread_mutex_lock(vtMutexPtr(vt));
    bool drained = true;
    while ((vtCountRaw(vt) > 0u || vtInFlightRaw(vt) > 0u) && !vtStopRequestedRaw(vt)) {
        i32 rc = pthread_cond_timedwait(vtDrainCondPtr(vt), vtMutexPtr(vt), &deadline);
        if (rc == ETIMEDOUT) {
            drained = (vtCountRaw(vt) == 0u && vtInFlightRaw(vt) == 0u);
            break;
        }
    }
    pthread_mutex_unlock(vtMutexPtr(vt));
    return drained;
}

u64 vthread_signal(vthread vt)
{
    if (!vt)
        return 0u;

    u64 nextVal = atomic_fetch_add_explicit(vtFencePtr(vt), 1u, memory_order_acq_rel) + 1u;
    (discard) VThreadLane_signal(vtGpuLaneRaw(vt), nextVal);
    return nextVal;
}

bool vthread_wait(vthread consumer, vthread producer, u64 fenceValue)
{
    if (!consumer || !producer)
        return false;

    if (fenceValue == 0u)
        return true;

    any cLane = vtGpuLaneRaw(consumer);
    any pLane = vtGpuLaneRaw(producer);
    if (cLane && pLane)
        return VThreadLane_wait(cLane, pLane, fenceValue);

    return atomic_load_explicit(vtFencePtr(producer), memory_order_acquire) >= fenceValue;
}

;;GETTER
u64 vthread_fenceValue(vthread vt)
{
    if (!vt)
        return 0u;

    return atomic_load_explicit(vtFencePtr(vt), memory_order_acquire);
}

;;GETTER
Graphics *vthread_graphics(vthread vt)
{
    if (!vt)
        return nullptr;

    return vtGraphicsRaw(vt);
}

;;GETTER
any vthread_gpuLane(vthread vt)
{
    if (!vt)
        return nullptr;

    return vtGpuLaneRaw(vt);
}

;;GETTER
VThreadRole vthread_role(vthread vt)
{
    if (!vt)
        return VTHREAD_ROLE_NONE;

    return vtRoleRaw(vt);
}

;;GETTER
string vthread_name(vthread vt)
{
    if (!vt)
        return "";

    return vtNameRaw(vt);
}

;;GETTER
bool vthread_isRunning(vthread vt)
{
    if (!vt)
        return false;

    return vtRunningRaw(vt);
}

;;GETTER
bool vthread_hasGpuLane(vthread vt)
{
    if (!vt)
        return false;

    return vtGpuLaneRaw(vt) != nullptr;
}

;;GETTER
u32 vthread_pendingCount(vthread vt)
{
    if (!vt)
        return 0u;

    pthread_mutex_t *mtx = vtMutexPtr(vt);
    pthread_mutex_lock(mtx);
    u32 total = vtCountRaw(vt) + vtInFlightRaw(vt);
    pthread_mutex_unlock(mtx);
    return total;
}
