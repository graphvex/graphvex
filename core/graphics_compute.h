#ifndef GRAPHVEX_CORE_GRAPHICS_COMPUTE_H
#define GRAPHVEX_CORE_GRAPHICS_COMPUTE_H

/**
 * core/graphics_compute.h -- universal GPU+CPU execution and synchronization
 * unit pairing one vfn (GPU command buffer), one optional CPU fn completion
 * callback, its own bounded GPU-to-CPU fence, and its own 64-bit monotonic
 * GPU-to-GPU timeline semaphore counter.
 *
 * Works identically for hardware rasterization (vfn_drawMesh / vfn_draw) and
 * compute passes (vfn_dispatch).
 */

#include "vex.h"
#include "core/vfn.h"

;;CLASSNAME("GraphicsCompute")

typedef struct GraphicsCompute GraphicsCompute;
typedef fn (*GraphicsComputeHostFn)(GraphicsCompute *self, bool ok, any userdata);

GraphicsCompute *GraphicsCompute_1(vthread lane);
GraphicsCompute *GraphicsCompute_3(vthread lane, GraphicsComputeHostFn hostFn, any userdata);
#define GraphicsCompute(...) CONSTRUCTOR_DISPATCH(GraphicsCompute, __VA_ARGS__)
fn GraphicsCompute_destroy(GraphicsCompute *self);

vfn GraphicsCompute_vfn(GraphicsCompute *self);
vthread GraphicsCompute_lane(const GraphicsCompute *self);
fn GraphicsCompute_setHostFn(GraphicsCompute *self, GraphicsComputeHostFn hostFn, any userdata);

u64 GraphicsCompute_execute(GraphicsCompute *self);
bool GraphicsCompute_waitFence(GraphicsCompute *self, u32 timeoutMs);
bool GraphicsCompute_waitSemaphore(GraphicsCompute *consumer,
                                   const GraphicsCompute *producer,
                                   u64 semaphoreValue);

u64 GraphicsCompute_semaphore(const GraphicsCompute *self);
bool GraphicsCompute_isFenceSignaled(const GraphicsCompute *self);
bool GraphicsCompute_lastOk(const GraphicsCompute *self);

#endif
