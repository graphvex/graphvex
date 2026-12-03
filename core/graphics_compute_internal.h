#ifndef GRAPHVEX_CORE_GRAPHICS_COMPUTE_INTERNAL_H
#define GRAPHVEX_CORE_GRAPHICS_COMPUTE_INTERNAL_H

#include "core/graphics_compute.h"
#include "sandcastles/nio/nio.h"
#include <pthread.h>

/**
 * Backing state for a universal GraphicsCompute execution unit.
 *
 * vthread lane                   - borrowed owning vthread command queue lane
 * vfn gpuFn                      - owned vfn GPU command buffer
 * GraphicsComputeHostFn hostFn   - optional CPU completion callback
 * any hostUserdata               - caller context forwarded to hostFn
 * pthread_mutex_t fenceMutex     - guards GPU-to-CPU fence state
 * pthread_cond_t fenceCond       - wakes waitFence callers on GPU completion
 * _Atomic u64 semaphoreValue     - monotonic GPU-to-GPU timeline semaphore counter
 * _Atomic u64 completedValue     - highest semaphore value completed by GPU
 * _Atomic bool fenceSignaled     - true when latest submitted work completed
 * _Atomic bool lastOk            - true when latest submitted work succeeded
 * SecureHandle selfHandle        - sandcastles backing allocation handle
 */
struct GraphicsCompute {
    vthread lane;
    vfn gpuFn;
    GraphicsComputeHostFn hostFn;
    any hostUserdata;
    pthread_mutex_t fenceMutex;
    pthread_cond_t fenceCond;
    _Atomic u64 semaphoreValue;
    _Atomic u64 completedValue;
    _Atomic bool fenceSignaled;
    _Atomic bool lastOk;
    SecureHandle selfHandle;
};

#endif
