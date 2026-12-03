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
any VThreadLane_open(Graphics g, string name)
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
static Graphics vtGraphicsRaw(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED) {
        Graphics empty;
        empty.id = 0u;
        empty.pointer = nullptr;
        return empty;
    }

    return (*x).graphics;
}

;;SETTER
static fn vtSetGraphics(vthread vt, Graphics g)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return;

    (*x).graphics = g;
}

;;GETTER
static any vtGpuLaneRaw(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return nullptr;

    return (*x).gpuLane;
}

;;SETTER
static fn vtSetGpuLane(vthread vt, any lane)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return;

    (*x).gpuLane = lane;
}

;;GETTER
static thread *vtWorkerPtr(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return nullptr;

    return &(*x).worker;
}

;;GETTER
static pthread_mutex_t *vtMutexPtr(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return nullptr;

    return &(*x).mutex;
}

;;GETTER
static pthread_cond_t *vtWakeCondPtr(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return nullptr;

    return &(*x).wakeCond;
}

;;GETTER
static pthread_cond_t *vtDrainCondPtr(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return nullptr;

    return &(*x).drainCond;
}

;;GETTER
static u32 vtHeadRaw(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return 0u;

    return (*x).head;
}

;;SETTER
static fn vtSetHead(vthread vt, u32 head)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return;

    (*x).head = head;
}

;;GETTER
static u32 vtTailRaw(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return 0u;

    return (*x).tail;
}

;;SETTER
static fn vtSetTail(vthread vt, u32 tail)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return;

    (*x).tail = tail;
}

;;GETTER
static u32 vtCountRaw(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return 0u;

    return (*x).count;
}

;;SETTER
static fn vtSetCount(vthread vt, u32 count)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return;

    (*x).count = count;
}

;;GETTER
static u32 vtInFlightRaw(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return 0u;

    return (*x).inFlight;
}

;;SETTER
static fn vtSetInFlight(vthread vt, u32 inFlight)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return;

    (*x).inFlight = inFlight;
}

;;GETTER
static u64 vtFenceLoad(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return 0u;

    return atomic_load_explicit(&(*x).fenceValue, memory_order_acquire);
}

;;GETTER
static fn vtFenceStore(vthread vt, u64 value)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return;

    atomic_store_explicit(&(*x).fenceValue, value, memory_order_release);
}

;;GETTER
static u64 vtFenceFetchAdd(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return 0u;

    return atomic_fetch_add_explicit(&(*x).fenceValue, 1u, memory_order_acq_rel) + 1u;
}

;;GETTER
static VThreadRole vtRoleRaw(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return VTHREAD_ROLE_NONE;

    return (*x).role;
}

;;SETTER
static fn vtSetRole(vthread vt, VThreadRole role)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return;

    (*x).role = role;
}

;;GETTER
static utf8 *vtNameMut(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return nullptr;

    return (*x).name;
}

;;GETTER
static string vtNameRaw(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return "";

    return (string) (*x).name;
}

;;GETTER
static bool vtRunningRaw(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return false;

    return (*x).running;
}

;;SETTER
static fn vtSetRunning(vthread vt, bool running)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return;

    (*x).running = running;
}

;;GETTER
static bool vtStopRequestedRaw(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return false;

    return (*x).stopRequested;
}

;;SETTER
static fn vtSetStopRequested(vthread vt, bool stop)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return;

    (*x).stopRequested = stop;
}

;;GETTER
static VThreadTask *vtQueueMut(vthread vt)
{
    vthreadData *x = vt.pointer;

    if (!x || x == FREED)
        return nullptr;

    return (*x).queue;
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
    vthreadData *x = vt.pointer;

    if (!x || x == FREED) {
        VThreadTask empty;
        empty.taskFn = nullptr;
        empty.userdata = nullptr;
        return empty;
    }

    return (*x).queue[idx];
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
    if (!arg)
        return nullptr;

    vthread vt;
    vt.id = TYPE_BYTE_ARRAY;
    vt.pointer = (vthreadData*) arg;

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
vthread vthread_3(Graphics g, VThreadRole role, string name)
{
    vthread empty;
    empty.id = 0u;
    empty.pointer = nullptr;

    vthreadData *data = (vthreadData*) Memory_alloc(TYPE_BYTE_ARRAY, Graphvex_arena(), sizeof(vthreadData));
    if (!data)
        return empty;

    memset(data, 0, sizeof(vthreadData));
    vthread vt;
    vt.id = TYPE_BYTE_ARRAY;
    vt.pointer = data;
    vtSetGraphics(vt, g);
    vtSetRole(vt, role);
    string label = (name && name[0] != '\0') ? name : vthread_roleName(role);
    vtCopyName(vtNameMut(vt), VTHREAD_NAME_CAP, label);

    pthread_mutex_init(vtMutexPtr(vt), nullptr);
    pthread_cond_init(vtWakeCondPtr(vt), nullptr);
    pthread_cond_init(vtDrainCondPtr(vt), nullptr);
    vtFenceStore(vt, 0u);

    any lane = VThreadLane_open(g, vtNameRaw(vt));
    vtSetGpuLane(vt, lane);
    vtSetRunning(vt, true);

    if (pthread_create(vtWorkerPtr(vt), nullptr, vthreadWorkerMain, data) != 0) {
        vtSetRunning(vt, false);
        VThreadLane_destroy(lane);
        vtSetGpuLane(vt, nullptr);
        pthread_cond_destroy(vtDrainCondPtr(vt));
        pthread_cond_destroy(vtWakeCondPtr(vt));
        pthread_mutex_destroy(vtMutexPtr(vt));
        Object_free(vt);
        return empty;
    }

    return vt;
}

;;CONSTRUCTOR
vthread vthread_2(Graphics g, VThreadRole role)
{
    return vthread_3(g, role, vthread_roleName(role));
}

;;DECONSTRUCT
fn vthread_destroy(vthread *vt)
{
    if (!vt)
        return;

    vthread handle = *vt;
    if (!handle.pointer || handle.pointer == FREED)
        return;

    pthread_mutex_lock(vtMutexPtr(handle));
    bool wasRunning = vtRunningRaw(handle);
    vtSetStopRequested(handle, true);
    pthread_cond_broadcast(vtWakeCondPtr(handle));
    pthread_cond_broadcast(vtDrainCondPtr(handle));
    pthread_mutex_unlock(vtMutexPtr(handle));

    if (wasRunning)
        pthread_join(*vtWorkerPtr(handle), nullptr);

    vtSetRunning(handle, false);
    VThreadLane_destroy(vtGpuLaneRaw(handle));
    vtSetGpuLane(handle, nullptr);
    pthread_cond_destroy(vtDrainCondPtr(handle));
    pthread_cond_destroy(vtWakeCondPtr(handle));
    pthread_mutex_destroy(vtMutexPtr(handle));

    Object_free(*vt);
}

bool vthread_submit(vthread vt, VThreadTaskFn taskFn, any userdata)
{
    if (!vt.pointer || vt.pointer == FREED || !taskFn)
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
    if (!vt.pointer || vt.pointer == FREED)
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
    if (!vt.pointer || vt.pointer == FREED)
        return 0u;

    u64 nextVal = vtFenceFetchAdd(vt);
    (discard) VThreadLane_signal(vtGpuLaneRaw(vt), nextVal);
    return nextVal;
}

bool vthread_wait(vthread consumer, vthread producer, u64 fenceValue)
{
    if (!consumer.pointer || consumer.pointer == FREED ||
        !producer.pointer || producer.pointer == FREED)
        return false;

    if (fenceValue == 0u)
        return true;

    any cLane = vtGpuLaneRaw(consumer);
    any pLane = vtGpuLaneRaw(producer);
    if (cLane && pLane)
        return VThreadLane_wait(cLane, pLane, fenceValue);

    return vtFenceLoad(producer) >= fenceValue;
}

;;GETTER
u64 vthread_fenceValue(vthread vt)
{
    if (!vt.pointer || vt.pointer == FREED)
        return 0u;

    return vtFenceLoad(vt);
}

;;GETTER
Graphics vthread_graphics(vthread vt)
{
    if (!vt.pointer || vt.pointer == FREED) {
        Graphics empty;
        empty.id = 0u;
        empty.pointer = nullptr;
        return empty;
    }

    return vtGraphicsRaw(vt);
}

;;GETTER
any vthread_gpuLane(vthread vt)
{
    if (!vt.pointer || vt.pointer == FREED)
        return nullptr;

    return vtGpuLaneRaw(vt);
}

;;GETTER
VThreadRole vthread_role(vthread vt)
{
    if (!vt.pointer || vt.pointer == FREED)
        return VTHREAD_ROLE_NONE;

    return vtRoleRaw(vt);
}

;;GETTER
string vthread_name(vthread vt)
{
    if (!vt.pointer || vt.pointer == FREED)
        return "";

    return vtNameRaw(vt);
}

;;GETTER
bool vthread_isRunning(vthread vt)
{
    if (!vt.pointer || vt.pointer == FREED)
        return false;

    return vtRunningRaw(vt);
}

;;GETTER
bool vthread_hasGpuLane(vthread vt)
{
    if (!vt.pointer || vt.pointer == FREED)
        return false;

    return vtGpuLaneRaw(vt) != nullptr;
}

;;GETTER
u32 vthread_pendingCount(vthread vt)
{
    if (!vt.pointer || vt.pointer == FREED)
        return 0u;

    pthread_mutex_t *mtx = vtMutexPtr(vt);
    pthread_mutex_lock(mtx);
    u32 total = vtCountRaw(vt) + vtInFlightRaw(vt);
    pthread_mutex_unlock(mtx);
    return total;
}
