#import <Foundation/Foundation.h>

#include "vex.h"
#include "core/vthread_internal.h"
#include "metal/mtl_lane.h"
#include "nio/graphvex_memory.h"

#include <string.h>

;;PLATFORM_EXCLUSIVE("macOS")
;;DEFINITION
/**
 * ============================================================================
 * DEFINITION: MtlVThreadLane (graphvex/api/metal/mtl_lane.m)
 * ============================================================================
 * Per-vthread Metal GPU lane. Creates an independent MTLCommandQueue and
 * MTLSharedEvent on the shared system MTLDevice so samplerate, meld, datamosh,
 * ramon, collage, and darling can encode and execute GPU work concurrently and
 * synchronize via GPU-side encodeSignalEvent / encodeWaitForEvent with zero
 * CPU waitUntilCompleted stalls.
 * ============================================================================
 */

;;OVERVIEW
/**
 * ============================================================================
 * MODULE: MtlVThreadLane (metal/mtl_lane.m)
 * ============================================================================
 * Metal backend hooks for vthread GPU lane lifecycle and timeline handoffs.
 *
 * --FUNCTIONS----------------------------
 * public   VThreadLane_open      creates MTLCommandQueue + MTLSharedEvent
 * public   VThreadLane_destroy   releases Metal queue, event, and lane block
 * public   VThreadLane_signal    encodes GPU-side MTLSharedEvent signal
 * public   VThreadLane_wait      encodes GPU-side MTLSharedEvent wait
 * ============================================================================
 */

;;GETTER
static id<MTLDevice> laneDevice(const MtlVThreadLane *l)
{
    return (*l).device;
}

;;SETTER
static fn laneSetDevice(MtlVThreadLane *l, id<MTLDevice> dev)
{
    (*l).device = dev;
}

;;GETTER
static id<MTLCommandQueue> laneQueue(const MtlVThreadLane *l)
{
    return (*l).queue;
}

;;SETTER
static fn laneSetQueue(MtlVThreadLane *l, id<MTLCommandQueue> q)
{
    (*l).queue = q;
}

;;GETTER
static id<MTLSharedEvent> laneEvent(const MtlVThreadLane *l)
{
    return (*l).event;
}

;;SETTER
static fn laneSetEvent(MtlVThreadLane *l, id<MTLSharedEvent> ev)
{
    (*l).event = ev;
}

;;GETTER
static SecureHandle laneSelfHandle(const MtlVThreadLane *l)
{
    return (*l).selfHandle;
}

;;SETTER
static fn laneSetSelfHandle(MtlVThreadLane *l, SecureHandle h)
{
    (*l).selfHandle = h;
}

id<MTLCommandQueue> MtlVThreadLane_queue(const MtlVThreadLane *l)
{
    if (!l)
        return nil;

    return laneQueue(l);
}

id<MTLSharedEvent> MtlVThreadLane_event(const MtlVThreadLane *l)
{
    if (!l)
        return nil;

    return laneEvent(l);
}

any VThreadLane_open(Graphics *g, string name)
{
    (discard) g;
    SecureMemoryArena *arena = Graphvex_secureArena();
    if (!arena)
        return nullptr;

    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    if (!dev)
        return nullptr;

    id<MTLCommandQueue> queue = [dev newCommandQueue];
    if (!queue) {
#if !__has_feature(objc_arc)
        [dev release];
#endif
        return nullptr;
    }

    if (name && name[0] != '\0')
        [queue setLabel:[NSString stringWithUTF8String:name]];

    id<MTLSharedEvent> ev = [dev newSharedEvent];
    if (!ev) {
#if !__has_feature(objc_arc)
        [queue release];
        [dev release];
#endif
        return nullptr;
    }

    SecureHandle handle = SecureMemoryArena_alloc(arena, 0u, sizeof(MtlVThreadLane));
    MtlVThreadLane *lane = (MtlVThreadLane*) SecureMemoryArena_resolve(arena, handle);
    if (!lane) {
#if !__has_feature(objc_arc)
        [ev release];
        [queue release];
        [dev release];
#endif
        return nullptr;
    }

    memset(lane, 0, sizeof(MtlVThreadLane));
    laneSetSelfHandle(lane, handle);
    laneSetDevice(lane, dev);
    laneSetQueue(lane, queue);
    laneSetEvent(lane, ev);
    return lane;
}

fn VThreadLane_destroy(any rawLane)
{
    MtlVThreadLane *lane = (MtlVThreadLane*) rawLane;
    if (!lane)
        return;

    id<MTLSharedEvent> ev = laneEvent(lane);
    id<MTLCommandQueue> q = laneQueue(lane);
    id<MTLDevice> dev = laneDevice(lane);
    laneSetEvent(lane, nil);
    laneSetQueue(lane, nil);
    laneSetDevice(lane, nil);

#if !__has_feature(objc_arc)
    if (ev)
        [ev release];
    if (q)
        [q release];
    if (dev)
        [dev release];
#else
    (discard) ev;
    (discard) q;
    (discard) dev;
#endif

    SecureHandle handle = laneSelfHandle(lane);
    SecureMemoryArena *arena = Graphvex_secureArena();
    if (arena)
        SecureMemoryArena_free(arena, handle);
}

bool VThreadLane_signal(any rawLane, u64 value)
{
    MtlVThreadLane *lane = (MtlVThreadLane*) rawLane;
    if (!lane)
        return false;

    id<MTLCommandQueue> q = laneQueue(lane);
    id<MTLSharedEvent> ev = laneEvent(lane);
    if (!q || !ev)
        return false;

    @autoreleasepool {
        id<MTLCommandBuffer> cb = [q commandBuffer];
        if (!cb)
            return false;

        [cb encodeSignalEvent:ev value:value];
        [cb commit];
    }

    return true;
}

bool VThreadLane_wait(any rawConsumer, any rawProducer, u64 value)
{
    MtlVThreadLane *consumer = (MtlVThreadLane*) rawConsumer;
    MtlVThreadLane *producer = (MtlVThreadLane*) rawProducer;
    if (!consumer || !producer)
        return false;

    id<MTLCommandQueue> cq = laneQueue(consumer);
    id<MTLSharedEvent> pev = laneEvent(producer);
    if (!cq || !pev)
        return false;

    @autoreleasepool {
        id<MTLCommandBuffer> cb = [cq commandBuffer];
        if (!cb)
            return false;

        [cb encodeWaitForEvent:pev value:value];
        [cb commit];
    }

    return true;
}
