#ifndef GRAPHVEX_MTL_LANE_H
#define GRAPHVEX_MTL_LANE_H

/**
 * metal/mtl_lane.h -- per-vthread Metal GPU execution lane owning an
 * independent MTLCommandQueue and MTLSharedEvent on the shared MTLDevice.
 */

#include "vex.h"
#include "sandcastles/nio/nio.h"

#if !defined(VEX_PLATFORM_APPLE)
#error "graphvex/metal/mtl_lane.h requires VEX_PLATFORM_APPLE"
#endif

#import <Metal/MTLDevice.h>
#import <Metal/MTLCommandQueue.h>
#import <Metal/MTLCommandBuffer.h>
#import <Metal/MTLEvent.h>

/**
 * Metal GPU lane state owned by one vthread.
 *
 * id<MTLDevice> device        - shared Metal device (retained)
 * id<MTLCommandQueue> queue   - dedicated per-vthread Metal command queue
 * id<MTLSharedEvent> event    - timeline event for zero-CPU-stall lane handoffs
 * SecureHandle selfHandle     - sandcastles backing allocation handle
 */
typedef struct MtlVThreadLane {
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    id<MTLSharedEvent> event;
    SecureHandle selfHandle;
} MtlVThreadLane;

id<MTLCommandQueue> MtlVThreadLane_queue(const MtlVThreadLane *l);
id<MTLSharedEvent> MtlVThreadLane_event(const MtlVThreadLane *l);

#endif
