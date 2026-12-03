#include "vex.h"
#include "metal/metal.h"
#include "metal/mtl_internal.h"
#include "metal/mtl_lane.h"
#include "shader/shader.h"
#include "nio/graphvex_memory.h"

#import <Foundation/NSString.h>
#import <Foundation/NSError.h>
#import <Foundation/NSThread.h>
#import <Metal/MTLTexture.h>
#import <Metal/MTLLibrary.h>
#import <Metal/MTLComputePipeline.h>
#import <Metal/MTLComputeCommandEncoder.h>
#import <Metal/MTLRenderPipeline.h>
#import <Metal/MTLRenderPass.h>
#import <Metal/MTLRenderCommandEncoder.h>
#import <Metal/MTLBlitCommandEncoder.h>
#import <QuartzCore/CALayer.h>
#import <QuartzCore/CATransaction.h>
#import <CoreGraphics/CGColorSpace.h>
#import <AppKit/NSView.h>
#import <AppKit/NSWindow.h>
#import <objc/message.h>
#import <dispatch/dispatch.h>
#include <math.h>
#include <string.h>

#define MTL_ERR_DEVICE_REMOVED 11

;;DEFINITION
/**
 * ============================================================================
 * DEFINITION: MetalGraphicsDriver
 * ============================================================================
 * Implements the core/driver.h GraphicsDriver seam on Apple Silicon and macOS
 * Metal over vio/ ImagePool slabs and IOSurface-backed GraphicsBackingImage
 * surfaces. Clear, copy, custom compute dispatch, hardware-instanced quad draw,
 * zero-copy IOSurface sampling, and triple-buffered (3-IOSurface) Surface
 * present execute on Metal with 100 ms bounded waits and latched device-lost.
 * ============================================================================
 */

;;OVERVIEW
/**
 * ============================================================================
 * CLASS: MetalGraphicsDriver (metal/mtl_graphics.m)
 * ============================================================================
 * Metal GraphicsDriver over ImagePool slabs and IOSurface GraphicsBackingImage.
 *
 * --CONSTRUCTORS-------------------------
 * public   Graphics_metal(...)   creates Metal-backed Graphics context
 *
 * --FUNCTIONS----------------------------
 * private  mtlImportBacking/mtlAllocBacking/mtlReleaseBacking  IOSurface backings
 * private  mtlAttachPool/mtlDetachPool                         sibling pool table
 * private  mtlSubmitCommands/mtlSubmitToSurface/mtlPresentImage execution paths
 * private  mtlRegisterShader                                   MSL pipeline cache
 * private  mtlDestroyGraphicsContext                           teardown
 * ============================================================================
 */

;;GETTER
static inline id<MTLDevice> MtlGfx_device(const MtlGraphicsContext *c)
{
    return (*c).device;
}

;;SETTER
static inline fn MtlGfx_setDevice(MtlGraphicsContext *c, id<MTLDevice> d)
{
    (*c).device = d;
}

;;GETTER
static inline id<MTLCommandQueue> MtlGfx_queue(const MtlGraphicsContext *c)
{
    return (*c).queue;
}

;;SETTER
static inline fn MtlGfx_setQueue(MtlGraphicsContext *c, id<MTLCommandQueue> q)
{
    (*c).queue = q;
}

;;GETTER
static inline id<MTLLibrary> MtlGfx_library(const MtlGraphicsContext *c)
{
    return (*c).builtinLibrary;
}

;;SETTER
static inline fn MtlGfx_setLibrary(MtlGraphicsContext *c, id<MTLLibrary> l)
{
    (*c).builtinLibrary = l;
}

;;GETTER
static inline id<MTLComputePipelineState> MtlGfx_clearPipe(const MtlGraphicsContext *c)
{
    return (*c).clearPipeline;
}

;;SETTER
static inline fn MtlGfx_setClearPipe(MtlGraphicsContext *c, id<MTLComputePipelineState> p)
{
    (*c).clearPipeline = p;
}

;;GETTER
static inline id<MTLComputePipelineState> MtlGfx_copyPipe(const MtlGraphicsContext *c)
{
    return (*c).copyPipeline;
}

;;SETTER
static inline fn MtlGfx_setCopyPipe(MtlGraphicsContext *c, id<MTLComputePipelineState> p)
{
    (*c).copyPipeline = p;
}

;;GETTER
static inline id<MTLComputePipelineState> MtlGfx_copyToTexPipe(const MtlGraphicsContext *c)
{
    return (*c).copyToTexPipeline;
}

;;SETTER
static inline fn MtlGfx_setCopyToTexPipe(MtlGraphicsContext *c, id<MTLComputePipelineState> p)
{
    (*c).copyToTexPipeline = p;
}

;;GETTER
static inline id<MTLComputePipelineState> MtlGfx_presentPipe(const MtlGraphicsContext *c)
{
    return (*c).presentPipeline;
}

;;SETTER
static inline fn MtlGfx_setPresentPipe(MtlGraphicsContext *c, id<MTLComputePipelineState> p)
{
    (*c).presentPipeline = p;
}

;;GETTER
static inline id<MTLComputePipelineState> MtlGfx_presentBackingRgbaPipe(const MtlGraphicsContext *c)
{
    return (*c).presentBackingRgbaPipe;
}

;;SETTER
static inline fn MtlGfx_setPresentBackingRgbaPipe(MtlGraphicsContext *c, id<MTLComputePipelineState> p)
{
    (*c).presentBackingRgbaPipe = p;
}

;;GETTER
static inline id<MTLComputePipelineState> MtlGfx_presentBackingNv12Pipe(const MtlGraphicsContext *c)
{
    return (*c).presentBackingNv12Pipe;
}

;;SETTER
static inline fn MtlGfx_setPresentBackingNv12Pipe(MtlGraphicsContext *c, id<MTLComputePipelineState> p)
{
    (*c).presentBackingNv12Pipe = p;
}

;;GETTER
static inline id<MTLComputePipelineState> MtlGfx_copyBackingRgbaPipe(const MtlGraphicsContext *c)
{
    return (*c).copyBackingRgbaPipe;
}

;;SETTER
static inline fn MtlGfx_setCopyBackingRgbaPipe(MtlGraphicsContext *c, id<MTLComputePipelineState> p)
{
    (*c).copyBackingRgbaPipe = p;
}

;;GETTER
static inline id<MTLComputePipelineState> MtlGfx_copyBackingNv12Pipe(const MtlGraphicsContext *c)
{
    return (*c).copyBackingNv12Pipe;
}

;;SETTER
static inline fn MtlGfx_setCopyBackingNv12Pipe(MtlGraphicsContext *c, id<MTLComputePipelineState> p)
{
    (*c).copyBackingNv12Pipe = p;
}

;;GETTER
static inline id<MTLTexture> MtlGfx_dummyTex(const MtlGraphicsContext *c)
{
    return (*c).dummyTex;
}

;;SETTER
static inline fn MtlGfx_setDummyTex(MtlGraphicsContext *c, id<MTLTexture> t)
{
    (*c).dummyTex = t;
}

;;GETTER
static inline id<MTLBuffer> MtlGfx_dummyBuf(const MtlGraphicsContext *c)
{
    return (*c).dummyBuf;
}

;;SETTER
static inline fn MtlGfx_setDummyBuf(MtlGraphicsContext *c, id<MTLBuffer> b)
{
    (*c).dummyBuf = b;
}

;;GETTER
static inline u32 MtlGfx_customCount(const MtlGraphicsContext *c)
{
    return (*c).customCount;
}

;;GETTER
static inline bool MtlGfx_surfacePurgeable(const MtlGraphicsContext *c)
{
    if (!c)
        return false;

    return (*c).surfacePurgeable;
}

;;SETTER
static inline fn MtlGfx_setSurfacePurgeable(MtlGraphicsContext *c, bool v)
{
    if (!c)
        return;

    (*c).surfacePurgeable = v;
}

;;GETTER
static inline _Atomic bool *MtlGfx_surfaceOpaqueMut(MtlGraphicsContext *c)
{
    return &(*c).surfaceOpaque;
}

;;GETTER
static inline bool MtlGfx_surfaceOpaque(const MtlGraphicsContext *c)
{
    if (!c)
        return true;

    return atomic_load_explicit(&(*c).surfaceOpaque, memory_order_relaxed);
}

static inline fn MtlGfx_setSurfaceOpaque(MtlGraphicsContext *c, bool v)
{
    if (!c)
        return;

    atomic_store_explicit(MtlGfx_surfaceOpaqueMut(c), v, memory_order_relaxed);
}

;;GETTER
static inline _Atomic f32 *MtlGfx_surfaceScaleMut(MtlGraphicsContext *c)
{
    return &(*c).surfaceScale;
}

;;GETTER
static inline f32 MtlGfx_surfaceScale(const MtlGraphicsContext *c)
{
    if (!c)
        return 1.0f;

    return atomic_load_explicit(&(*c).surfaceScale, memory_order_relaxed);
}

static inline fn MtlGfx_setSurfaceScale(MtlGraphicsContext *c, f32 v)
{
    if (!c)
        return;

    atomic_store_explicit(MtlGfx_surfaceScaleMut(c), v > 0.0f ? v : 1.0f, memory_order_relaxed);
}

;;GETTER
static inline _Atomic bool *MtlGfx_surfaceLiveResizeMut(MtlGraphicsContext *c)
{
    return &(*c).surfaceLiveResize;
}

;;GETTER
static inline bool MtlGfx_surfaceLiveResize(const MtlGraphicsContext *c)
{
    if (!c)
        return false;

    return atomic_load_explicit(&(*c).surfaceLiveResize, memory_order_relaxed);
}

static inline fn MtlGfx_setSurfaceLiveResize(MtlGraphicsContext *c, bool v)
{
    if (!c)
        return;

    atomic_store_explicit(MtlGfx_surfaceLiveResizeMut(c), v, memory_order_relaxed);
}

;;GETTER
static inline _Atomic bool *MtlGfx_surfaceHdrMut(MtlGraphicsContext *c)
{
    return &(*c).surfaceHdr;
}

;;GETTER
static inline bool MtlGfx_surfaceHdr(const MtlGraphicsContext *c)
{
    if (!c)
        return false;

    return atomic_load_explicit(&(*c).surfaceHdr, memory_order_relaxed);
}

static inline fn MtlGfx_setSurfaceHdr(MtlGraphicsContext *c, bool v)
{
    if (!c)
        return;

    atomic_store_explicit(MtlGfx_surfaceHdrMut(c), v, memory_order_relaxed);
}

;;GETTER
static inline _Atomic f32 *MtlGfx_surfaceHdrHeadroomMut(MtlGraphicsContext *c)
{
    return &(*c).surfaceHdrHeadroom;
}

;;GETTER
static inline f32 MtlGfx_surfaceHdrHeadroom(const MtlGraphicsContext *c)
{
    if (!c)
        return 1.0f;

    return atomic_load_explicit(&(*c).surfaceHdrHeadroom, memory_order_relaxed);
}

static inline fn MtlGfx_setSurfaceHdrHeadroom(MtlGraphicsContext *c, f32 v)
{
    if (!c)
        return;

    atomic_store_explicit(MtlGfx_surfaceHdrHeadroomMut(c), v >= 1.0f ? v : 1.0f, memory_order_relaxed);
}

;;GETTER
static inline bool MtlGfx_presentIsHdr(const MtlGraphicsContext *c)
{
    if (!c)
        return false;

    return (*c).presentIsHdr;
}

;;SETTER
static inline fn MtlGfx_setPresentIsHdr(MtlGraphicsContext *c, bool v)
{
    if (!c)
        return;

    (*c).presentIsHdr = v;
}

;;INTENTION("Epoch gate: a Thread 0 present or a live-resize start bumps the epoch, so a main-queue publish queued earlier by the background thread sees a stale epoch and drops itself instead of overwriting the newer resize frame. invalidate() makes every still-queued publish a no-op once the context is torn down.")
/**
 * Shared between the Metal context and every queued main-queue publish.
 * Retained by each queued block, so it outlives the context safely.
 *
 * u64 epoch  - bumped whenever Thread 0 presents or a live resize begins
 * bool alive - cleared by invalidate when the context is destroyed
 */
@interface MtlPresentGate : NSObject {
    _Atomic u64 _epoch;
    _Atomic bool _alive;
}
- (u64)epoch;
- (u64)bumpEpoch;
- (bool)isAlive;
- (discard)invalidate;
@end

@implementation MtlPresentGate
/** Start alive at epoch zero. */
- (id)init {
    self = [super init];
    if (self != nil) {
        atomic_store_explicit(&_epoch, 0u, memory_order_relaxed);
        atomic_store_explicit(&_alive, true, memory_order_release);
    }
    return self;
}

/** Read the current epoch. */
- (u64)epoch {
    return atomic_load_explicit(&_epoch, memory_order_acquire);
}

/** Advance the epoch and return the new value. */
- (u64)bumpEpoch {
    return atomic_fetch_add_explicit(&_epoch, 1u, memory_order_acq_rel) + 1u;
}

/** True until the owning context invalidates the gate. */
- (bool)isAlive {
    return atomic_load_explicit(&_alive, memory_order_acquire);
}

/** Mark the context dead and bump the epoch so queued publishes drop. */
- (discard)invalidate {
    atomic_store_explicit(&_alive, false, memory_order_release);
    atomic_fetch_add_explicit(&_epoch, 1u, memory_order_acq_rel);
}
@end

;;GETTER
static inline MtlPresentGate *MtlGfx_presentGate(const MtlGraphicsContext *c)
{
    if (!c)
        return nil;

    return (MtlPresentGate*) (*c).presentGate;
}

;;SETTER
static inline fn MtlGfx_setPresentGate(MtlGraphicsContext *c, MtlPresentGate *gate)
{
    if (!c)
        return;

    (*c).presentGate = gate;
}

;;SETTER
static inline fn MtlGfx_setCustomCount(MtlGraphicsContext *c, u32 n)
{
    (*c).customCount = n;
}

;;GETTER
static inline u32 MtlGfx_cachedLibCount(const MtlGraphicsContext *c)
{
    return (*c).cachedLibCount;
}

;;SETTER
static inline fn MtlGfx_setCachedLibCount(MtlGraphicsContext *c, u32 n)
{
    (*c).cachedLibCount = n;
}

;;GETTER
static inline id<MTLLibrary> MtlGfx_cachedLibAt(const MtlGraphicsContext *c, u32 idx)
{
    return (*c).cachedLibraries[idx];
}

;;SETTER
static inline fn MtlGfx_setCachedLibAt(MtlGraphicsContext *c, u32 idx, id<MTLLibrary> lib)
{
    (*c).cachedLibraries[idx] = lib;
}

;;GETTER
static inline string MtlGfx_cachedLibPathAt(const MtlGraphicsContext *c, u32 idx)
{
    return (*c).cachedLibPaths[idx];
}

;;SETTER
static inline fn MtlGfx_setCachedLibPathAt(MtlGraphicsContext *c, u32 idx, string path)
{
    if (!c || !path || idx >= MTL_MAX_CACHED_LIBS)
        return;

    u32 i = 0u;
    while (i + 1u < MTL_LIB_PATH_CAP && path[i] != '\0') {
        (*c).cachedLibPaths[idx][i] = path[i];
        i++;
    }
    (*c).cachedLibPaths[idx][i] = '\0';
}

;;GETTER
static inline id<MTLComputePipelineState> MtlGfx_customPipeAt(const MtlGraphicsContext *c, u32 idx)
{
    return (*c).customPipelines[idx];
}

;;SETTER
static inline fn MtlGfx_setCustomPipeAt(MtlGraphicsContext *c, u32 idx, id<MTLComputePipelineState> p)
{
    (*c).customPipelines[idx] = p;
}

;;GETTER
static inline id<MTLRenderPipelineState> MtlGfx_renderPipeAt(const MtlGraphicsContext *c, u32 idx)
{
    return (*c).renderPipelines[idx];
}

;;SETTER
static inline fn MtlGfx_setRenderPipeAt(MtlGraphicsContext *c, u32 idx, id<MTLRenderPipelineState> p)
{
    (*c).renderPipelines[idx] = p;
}

;;GETTER
static inline id<MTLRenderPipelineState> MtlGfx_surfaceRenderPipeAt(const MtlGraphicsContext *c, u32 idx)
{
    return (*c).surfaceRenderPipelines[idx];
}

;;SETTER
static inline fn MtlGfx_setSurfaceRenderPipeAt(MtlGraphicsContext *c, u32 idx, id<MTLRenderPipelineState> p)
{
    (*c).surfaceRenderPipelines[idx] = p;
}

;;GETTER
static inline id<MTLRenderPipelineState> MtlGfx_hdrSurfaceRenderPipeAt(const MtlGraphicsContext *c, u32 idx)
{
    return (*c).hdrSurfaceRenderPipelines[idx];
}

;;SETTER
static inline fn MtlGfx_setHdrSurfaceRenderPipeAt(MtlGraphicsContext *c, u32 idx, id<MTLRenderPipelineState> p)
{
    (*c).hdrSurfaceRenderPipelines[idx] = p;
}

;;GETTER
static inline id<MTLRenderPipelineState> MtlGfx_meshRenderPipeAt(const MtlGraphicsContext *c, u32 idx)
{
    return (*c).meshRenderPipelines[idx];
}

;;SETTER
static inline fn MtlGfx_setMeshRenderPipeAt(MtlGraphicsContext *c, u32 idx, id<MTLRenderPipelineState> p)
{
    (*c).meshRenderPipelines[idx] = p;
}

;;GETTER
static inline id<MTLTexture> MtlGfx_depthTex(const MtlGraphicsContext *c)
{
    return (*c).depthTex;
}

;;SETTER
static inline fn MtlGfx_setDepthTex(MtlGraphicsContext *c, id<MTLTexture> t, u32 w, u32 h)
{
    (*c).depthTex = t;
    (*c).depthTexW = w;
    (*c).depthTexH = h;
}

;;GETTER
static inline u32 MtlGfx_depthTexW(const MtlGraphicsContext *c)
{
    return (*c).depthTexW;
}

;;GETTER
static inline u32 MtlGfx_depthTexH(const MtlGraphicsContext *c)
{
    return (*c).depthTexH;
}

;;GETTER
static inline id<MTLDepthStencilState> MtlGfx_depthStateRW(const MtlGraphicsContext *c)
{
    return (*c).depthStateReadWrite;
}

;;SETTER
static inline fn MtlGfx_setDepthStateRW(MtlGraphicsContext *c, id<MTLDepthStencilState> s)
{
    (*c).depthStateReadWrite = s;
}

;;GETTER
static inline id<MTLDepthStencilState> MtlGfx_depthStateRO(const MtlGraphicsContext *c)
{
    return (*c).depthStateReadOnly;
}

;;SETTER
static inline fn MtlGfx_setDepthStateRO(MtlGraphicsContext *c, id<MTLDepthStencilState> s)
{
    (*c).depthStateReadOnly = s;
}

;;GETTER
static inline id<MTLTexture> MtlGfx_renderTex(const MtlGraphicsContext *c)
{
    return (*c).renderTex;
}

;;SETTER
static inline fn MtlGfx_setRenderTex(MtlGraphicsContext *c, id<MTLTexture> t, u32 w, u32 h)
{
    (*c).renderTex = t;
    (*c).renderTexW = w;
    (*c).renderTexH = h;
}

;;GETTER
static inline u32 MtlGfx_renderTexW(const MtlGraphicsContext *c)
{
    return (*c).renderTexW;
}

;;GETTER
static inline u32 MtlGfx_renderTexH(const MtlGraphicsContext *c)
{
    return (*c).renderTexH;
}

;;GETTER
static inline IOSurfaceRef MtlGfx_presentSurfaceAt(const MtlGraphicsContext *c, u32 idx)
{
    return (*c).presentSurfaces[idx];
}

;;SETTER
static inline fn MtlGfx_setPresentSurfaceAt(MtlGraphicsContext *c, u32 idx, IOSurfaceRef s)
{
    (*c).presentSurfaces[idx] = s;
}

;;GETTER
static inline id<MTLTexture> MtlGfx_presentTexAt(const MtlGraphicsContext *c, u32 idx)
{
    return (*c).presentTextures[idx];
}

;;SETTER
static inline fn MtlGfx_setPresentTexAt(MtlGraphicsContext *c, u32 idx, id<MTLTexture> t)
{
    (*c).presentTextures[idx] = t;
}

;;GETTER
static inline id<MTLTexture> MtlGfx_presentSrgbAt(const MtlGraphicsContext *c, u32 idx)
{
    return (*c).presentSrgbViews[idx];
}

;;SETTER
static inline fn MtlGfx_setPresentSrgbAt(MtlGraphicsContext *c, u32 idx, id<MTLTexture> t)
{
    (*c).presentSrgbViews[idx] = t;
}

;;GETTER
static inline u32 MtlGfx_presentW(const MtlGraphicsContext *c)
{
    return (*c).presentW;
}

;;GETTER
static inline u32 MtlGfx_presentH(const MtlGraphicsContext *c)
{
    return (*c).presentH;
}

;;SETTER
static inline fn MtlGfx_setPresentSize(MtlGraphicsContext *c, u32 w, u32 h)
{
    (*c).presentW = w;
    (*c).presentH = h;
}

;;GETTER
static inline u32 MtlGfx_presentIndex(const MtlGraphicsContext *c)
{
    return (*c).presentIndex;
}

;;SETTER
static inline fn MtlGfx_setPresentIndex(MtlGraphicsContext *c, u32 idx)
{
    (*c).presentIndex = idx;
}

;;GETTER
static inline bool MtlGfx_ownsDevice(const MtlGraphicsContext *c)
{
    return (*c).ownsDevice;
}

;;SETTER
static inline fn MtlGfx_setOwnsDevice(MtlGraphicsContext *c, bool v)
{
    (*c).ownsDevice = v;
}

;;GETTER
static inline id<MTLCommandBuffer> MtlGfx_pendingPresent(const MtlGraphicsContext *c)
{
    return (*c).pendingPresent;
}

;;SETTER
static inline fn MtlGfx_setPendingPresent(MtlGraphicsContext *c, id<MTLCommandBuffer> cmd)
{
    (*c).pendingPresent = cmd;
}

;;GETTER
static inline bool *MtlGfx_deviceLostPtr(MtlGraphicsContext *c)
{
    return &(*c).deviceLost;
}

;;GETTER
static inline bool MtlGfx_syncPresent(const MtlGraphicsContext *c)
{
    return (*c).syncPresent;
}

;;SETTER
static inline fn MtlGfx_setSyncPresent(MtlGraphicsContext *c, bool v)
{
    (*c).syncPresent = v;
}

;;GETTER
static inline SecureHandle MtlGfx_selfHandle(const MtlGraphicsContext *c)
{
    return (*c).selfHandle;
}

;;SETTER
static inline fn MtlGfx_setSelfHandle(MtlGraphicsContext *c, SecureHandle h)
{
    (*c).selfHandle = h;
}

;;GETTER
static inline u32 MtlGfx_auxPoolCount(const MtlGraphicsContext *c)
{
    if (!c)
        return 0u;

    return (*c).auxPoolCount;
}

;;SETTER
static inline fn MtlGfx_setAuxPoolCount(MtlGraphicsContext *c, u32 count)
{
    if (!c)
        return;

    (*c).auxPoolCount = count;
}

;;GETTER
static inline ImagePool MtlGfx_auxPoolAt(const MtlGraphicsContext *c, u32 idx)
{
    if (!c || idx >= GRAPHICS_MAX_AUX_POOLS) {
        ImagePool empty;
        empty.id = 0u;
        empty.pointer = nullptr;
        return empty;
    }

    return (*c).auxPools[idx];
}

;;SETTER
static inline fn MtlGfx_setAuxPoolAt(MtlGraphicsContext *c, u32 idx, ImagePool p)
{
    if (!c || idx >= GRAPHICS_MAX_AUX_POOLS)
        return;

    (*c).auxPools[idx] = p;
}

;;GETTER
static inline MtlBackingEntry *MtlGfx_backingMut(MtlGraphicsContext *c, u32 idx)
{
    if (!c || idx >= MTL_MAX_BACKING_IMAGES)
        return nullptr;

    return &(*c).backings[idx];
}

;;GETTER
static inline pthread_mutex_t *MtlGfx_backingLock(MtlGraphicsContext *c)
{
    if (!c)
        return nullptr;

    return &(*c).backingLock;
}

;;GETTER
static inline const MtlBackingEntry *MtlGfx_backingConst(const MtlGraphicsContext *c, u32 idx)
{
    if (!c || idx >= MTL_MAX_BACKING_IMAGES)
        return nullptr;

    return &(*c).backings[idx];
}

;;GETTER
static inline bool MtlBacking_live(const MtlBackingEntry *e)
{
    if (!e)
        return false;

    return (*e).live;
}

;;GETTER
static inline IOSurfaceRef MtlBacking_surface(const MtlBackingEntry *e)
{
    if (!e)
        return nullptr;

    return (*e).surface;
}

;;GETTER
static inline id<MTLTexture> MtlBacking_plane0(const MtlBackingEntry *e)
{
    return (*e).plane0;
}

;;GETTER
static inline id<MTLTexture> MtlBacking_plane1(const MtlBackingEntry *e)
{
    return (*e).plane1;
}

;;GETTER
static inline PixelFormat MtlBacking_format(const MtlBackingEntry *e)
{
    if (!e)
        return PIXEL_FORMAT_RGBA8_UNORM;

    return (*e).format;
}

;;GETTER
static inline bool MtlBacking_ownsSurface(const MtlBackingEntry *e)
{
    if (!e)
        return false;

    return (*e).ownsSurface;
}

;;SETTER
static inline fn MtlBacking_set(MtlBackingEntry *e, IOSurfaceRef surf,
                                id<MTLTexture> p0, id<MTLTexture> p1,
                                u32 w, u32 h, u32 strideBytes,
                                PixelFormat fmt, u32 planeCount, bool owns)
{
    if (!e)
        return;

    (*e).surface = surf;
    (*e).plane0 = p0;
    (*e).plane1 = p1;
    (*e).width = w;
    (*e).height = h;
    (*e).strideBytes = strideBytes;
    (*e).format = fmt;
    (*e).planeCount = planeCount;
    (*e).ownsSurface = owns;
    (*e).live = true;
}

;;SETTER
static inline fn MtlBacking_clear(MtlBackingEntry *e)
{
    if (!e)
        return;

    memset(e, 0, sizeof(MtlBackingEntry));
}

static const u8 MTL_BUILTIN_EMBED[] = {
#embed "builtin.metal"
    , 0
};

static id<MTLLibrary> mtlLoadBuiltinLibrary(id<MTLDevice> dev)
{
    NSError *err = nil;
    NSString *src = [NSString stringWithUTF8String:(string) MTL_BUILTIN_EMBED];
    return [dev newLibraryWithSource:src options:nil error:&err];
}

static bool mtlResolveBufferInPool(ImagePool pool, vpointer addr, bytes len,
                                   id<MTLBuffer> *outBuf, bytes *outOffset)
{
    ImageSlabInfo slab;
    memset(&slab, 0, sizeof(ImageSlabInfo));
    bytes off = 0u;
    if (!ImagePool_findByGpu(pool, addr, len, &slab, &off))
        return false;

    any rawHandle = MtlImageSlab_driverHandle(&slab);
    if (rawHandle == nullptr)
        return false;

    MtlSlabHandle *handle = (MtlSlabHandle*) rawHandle;
    id<MTLBuffer> buf = MtlSlabHandle_buffer(handle);
    if (buf == nil)
        return false;

    *outBuf = buf;
    *outOffset = off;
    return true;
}

static bool mtlResolveBuffer(const MtlGraphicsContext *ctx, ImagePool pool,
                             vpointer addr, bytes len,
                             id<MTLBuffer> *outBuf, bytes *outOffset)
{
    if (addr == 0u || len == 0u || outBuf == nullptr || outOffset == nullptr)
        return false;

    if (pool.pointer != nullptr && pool.pointer != FREED &&
        mtlResolveBufferInPool(pool, addr, len, outBuf, outOffset))
        return true;

    if (ctx != nullptr) {
        u32 nAux = MtlGfx_auxPoolCount(ctx);
        for (u32 i = 0u; i < nAux; i++) {
            ImagePool aux = MtlGfx_auxPoolAt(ctx, i);
            if (aux.pointer != nullptr && aux.pointer != FREED &&
                mtlResolveBufferInPool(aux, addr, len, outBuf, outOffset))
                return true;
        }
    }
    return false;
}

static bool mtlResolveBacking(MtlGraphicsContext *ctx, u32 backingSlot,
                              id<MTLTexture> *outPlane0, id<MTLTexture> *outPlane1,
                              PixelFormat *outFmt)
{
    if (!ctx || backingSlot == 0u || backingSlot > MTL_MAX_BACKING_IMAGES)
        return false;

    pthread_mutex_t *lock = MtlGfx_backingLock(ctx);
    pthread_mutex_lock(lock);
    const MtlBackingEntry *entry = MtlGfx_backingConst(ctx, backingSlot - 1u);
    if (!MtlBacking_live(entry)) {
        pthread_mutex_unlock(lock);
        return false;
    }

    id<MTLTexture> p0 = MtlBacking_plane0(entry);
    id<MTLTexture> p1 = MtlBacking_plane1(entry);
    PixelFormat fmt = MtlBacking_format(entry);
    pthread_mutex_unlock(lock);

    if (p0 == nil)
        return false;

    if (outPlane0)
        *outPlane0 = p0;

    if (outPlane1)
        *outPlane1 = p1;

    if (outFmt)
        *outFmt = fmt;

    return true;
}

static bool mtlImportBacking(any context, any nativeBacking,
                             u32 width, u32 height, PixelFormat format,
                             bool ownsSurface,
                             u32 *outBackingSlot, u32 *outPlaneCount,
                             u32 *outStrideBytes)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (!ctx || !nativeBacking || width == 0u || height == 0u || !outBackingSlot)
        return false;

    IOSurfaceRef surf = (IOSurfaceRef) nativeBacking;
    id<MTLDevice> dev = MtlGfx_device(ctx);
    id<MTLTexture> p0 = nil;
    id<MTLTexture> p1 = nil;
    u32 planeCount = 1u;
    u32 strideBytes = 0u;

    if (format == PIXEL_FORMAT_NV12) {
        if (IOSurfaceGetPlaneCount(surf) < 2u)
            return false;

        u32 uvW = (width + 1u) / 2u;
        u32 uvH = (height + 1u) / 2u;
        MTLTextureDescriptor *yDesc = [MTLTextureDescriptor
            texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm
                                         width:(NSUInteger) width
                                        height:(NSUInteger) height
                                     mipmapped:NO];
        yDesc.storageMode = MTLStorageModeShared;
        yDesc.usage = MTLTextureUsageShaderRead;
        p0 = [dev newTextureWithDescriptor:yDesc iosurface:surf plane:0u];

        MTLTextureDescriptor *uvDesc = [MTLTextureDescriptor
            texture2DDescriptorWithPixelFormat:MTLPixelFormatRG8Unorm
                                         width:(NSUInteger) uvW
                                        height:(NSUInteger) uvH
                                     mipmapped:NO];
        uvDesc.storageMode = MTLStorageModeShared;
        uvDesc.usage = MTLTextureUsageShaderRead;
        p1 = [dev newTextureWithDescriptor:uvDesc iosurface:surf plane:1u];

        if (p0 == nil || p1 == nil) {
            if (p0 != nil)
                [p0 release];
            if (p1 != nil)
                [p1 release];
            return false;
        }
        planeCount = 2u;
        strideBytes = (u32) IOSurfaceGetBytesPerRowOfPlane(surf, 0u);
    } else {
        u32 pf = (u32) IOSurfaceGetPixelFormat(surf);
        MTLPixelFormat mtlFmt = (pf == 0x42475241u)
            ? MTLPixelFormatBGRA8Unorm
            : MTLPixelFormatRGBA8Unorm;
        MTLTextureDescriptor *desc = [MTLTextureDescriptor
            texture2DDescriptorWithPixelFormat:mtlFmt
                                         width:(NSUInteger) width
                                        height:(NSUInteger) height
                                     mipmapped:NO];
        desc.storageMode = MTLStorageModeShared;
        desc.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget;
        p0 = [dev newTextureWithDescriptor:desc iosurface:surf plane:0u];
        if (p0 == nil)
            return false;

        planeCount = 1u;
        strideBytes = (u32) IOSurfaceGetBytesPerRow(surf);
    }

    if (strideBytes == 0u)
        strideBytes = width * PixelFormat_bytesPerPixel(format);

    pthread_mutex_t *lock = MtlGfx_backingLock(ctx);
    pthread_mutex_lock(lock);
    u32 freeIdx = MTL_MAX_BACKING_IMAGES;
    for (u32 i = 0u; i < MTL_MAX_BACKING_IMAGES; i++) {
        if (!MtlBacking_live(MtlGfx_backingConst(ctx, i))) {
            freeIdx = i;
            break;
        }
    }
    if (freeIdx >= MTL_MAX_BACKING_IMAGES) {
        pthread_mutex_unlock(lock);
        if (p1 != nil)
            [p1 release];
        if (p0 != nil)
            [p0 release];
        return false;
    }

    if (!ownsSurface) {
        CFRetain(surf);
        IOSurfaceIncrementUseCount(surf);
    }

    MtlBackingEntry *entry = MtlGfx_backingMut(ctx, freeIdx);
    MtlBacking_set(entry, surf, p0, p1, width, height, strideBytes, format, planeCount, ownsSurface);
    pthread_mutex_unlock(lock);

    *outBackingSlot = freeIdx + 1u;
    if (outPlaneCount)
        *outPlaneCount = planeCount;

    if (outStrideBytes)
        *outStrideBytes = strideBytes;

    return true;
}

static bool mtlAllocBacking(any context, u32 width, u32 height, PixelFormat format,
                            any *outNativeBacking, u32 *outBackingSlot,
                            u32 *outPlaneCount, u32 *outStrideBytes)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (!ctx || width == 0u || height == 0u || !outBackingSlot)
        return false;

    @autoreleasepool {
        IOSurfaceRef surf = nullptr;
        if (format == PIXEL_FORMAT_NV12) {
            u32 yStride = (width + 63u) & ~63u;
            u32 uvW = (width + 1u) / 2u;
            u32 uvH = (height + 1u) / 2u;
            u32 uvStride = ((uvW * 2u) + 63u) & ~63u;
            u32 ySize = yStride * height;
            u32 uvSize = uvStride * uvH;
            NSArray *planes = @[
                @{
                    (id) kIOSurfacePlaneWidth: @(width),
                    (id) kIOSurfacePlaneHeight: @(height),
                    (id) kIOSurfacePlaneBytesPerElement: @(1u),
                    (id) kIOSurfacePlaneBytesPerRow: @(yStride),
                    (id) kIOSurfacePlaneOffset: @(0u),
                    (id) kIOSurfacePlaneSize: @(ySize),
                },
                @{
                    (id) kIOSurfacePlaneWidth: @(uvW),
                    (id) kIOSurfacePlaneHeight: @(uvH),
                    (id) kIOSurfacePlaneBytesPerElement: @(2u),
                    (id) kIOSurfacePlaneBytesPerRow: @(uvStride),
                    (id) kIOSurfacePlaneOffset: @(ySize),
                    (id) kIOSurfacePlaneSize: @(uvSize),
                },
            ];
            NSDictionary *props = @{
                (id) kIOSurfaceWidth: @(width),
                (id) kIOSurfaceHeight: @(height),
                (id) kIOSurfacePixelFormat: @(0x34323076u),
                (id) kIOSurfacePlaneInfo: planes,
                (id) kIOSurfaceAllocSize: @(ySize + uvSize),
            };
            surf = IOSurfaceCreate((CFDictionaryRef) props);
        } else {
            u32 rowBytes = ((width * 4u) + 63u) & ~63u;
            NSDictionary *props = @{
                (id) kIOSurfaceWidth: @(width),
                (id) kIOSurfaceHeight: @(height),
                (id) kIOSurfaceBytesPerElement: @(4u),
                (id) kIOSurfaceBytesPerRow: @(rowBytes),
                (id) kIOSurfacePixelFormat: @(0x52474241u),
            };
            surf = IOSurfaceCreate((CFDictionaryRef) props);
        }

        if (surf == nullptr)
            return false;

        if (!mtlImportBacking(context, (any) surf, width, height, format, true,
                              outBackingSlot, outPlaneCount, outStrideBytes)) {
            CFRelease(surf);
            return false;
        }
        if (outNativeBacking)
            *outNativeBacking = (any) surf;

        return true;
    }
}

static fn mtlReleaseBacking(any context, u32 backingSlot)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (!ctx || backingSlot == 0u || backingSlot > MTL_MAX_BACKING_IMAGES)
        return;

    pthread_mutex_t *lock = MtlGfx_backingLock(ctx);
    pthread_mutex_lock(lock);
    MtlBackingEntry *entry = MtlGfx_backingMut(ctx, backingSlot - 1u);
    if (!MtlBacking_live(entry)) {
        pthread_mutex_unlock(lock);
        return;
    }

    id<MTLTexture> p1 = MtlBacking_plane1(entry);
    id<MTLTexture> p0 = MtlBacking_plane0(entry);
    IOSurfaceRef surf = MtlBacking_surface(entry);
    bool ownsSurf = MtlBacking_ownsSurface(entry);
    MtlBacking_clear(entry);
    pthread_mutex_unlock(lock);

    if (p1 != nil)
        [p1 release];

    if (p0 != nil)
        [p0 release];

    if (surf != nullptr) {
        if (!ownsSurf)
            IOSurfaceDecrementUseCount(surf);

        CFRelease(surf);
    }
}

static bool mtlSetBackingPurgeable(any context, u32 backingSlot, bool purgeable)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (!ctx || backingSlot == 0u || backingSlot > MTL_MAX_BACKING_IMAGES)
        return false;

    pthread_mutex_t *lock = MtlGfx_backingLock(ctx);
    pthread_mutex_lock(lock);
    const MtlBackingEntry *entry = MtlGfx_backingConst(ctx, backingSlot - 1u);
    if (!MtlBacking_live(entry)) {
        pthread_mutex_unlock(lock);
        return false;
    }

    IOSurfaceRef surf = MtlBacking_surface(entry);
    if (surf == nullptr) {
        pthread_mutex_unlock(lock);
        return false;
    }

    u32 state = purgeable ? kIOSurfacePurgeableVolatile : kIOSurfacePurgeableNonVolatile;
    bool ok = IOSurfaceSetPurgeable(surf, state, nullptr) == kIOReturnSuccess;
    pthread_mutex_unlock(lock);
    return ok;
}

static bool mtlIsBackingInUse(any context, u32 backingSlot)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (!ctx || backingSlot == 0u || backingSlot > MTL_MAX_BACKING_IMAGES)
        return false;

    pthread_mutex_t *lock = MtlGfx_backingLock(ctx);
    pthread_mutex_lock(lock);
    const MtlBackingEntry *entry = MtlGfx_backingConst(ctx, backingSlot - 1u);
    if (!MtlBacking_live(entry)) {
        pthread_mutex_unlock(lock);
        return false;
    }

    IOSurfaceRef surf = MtlBacking_surface(entry);
    bool ownsSurf = MtlBacking_ownsSurface(entry);
    i32 threshold = ownsSurf ? 0 : 1;
    bool inUse = (surf != nullptr && IOSurfaceGetUseCount(surf) > threshold) ? true : false;
    pthread_mutex_unlock(lock);
    return inUse;
}

static bool mtlAttachPool(any context, ImagePool auxPool)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (!ctx || auxPool.pointer == nullptr || auxPool.pointer == FREED)
        return false;

    u32 count = MtlGfx_auxPoolCount(ctx);
    for (u32 i = 0u; i < count; i++) {
        if (MtlGfx_auxPoolAt(ctx, i).pointer == auxPool.pointer)
            return true;
    }
    if (count >= GRAPHICS_MAX_AUX_POOLS)
        return false;

    MtlGfx_setAuxPoolAt(ctx, count, auxPool);
    MtlGfx_setAuxPoolCount(ctx, count + 1u);
    return true;
}

static fn mtlDetachPool(any context, ImagePool auxPool)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (!ctx || auxPool.pointer == nullptr || auxPool.pointer == FREED)
        return;

    u32 count = MtlGfx_auxPoolCount(ctx);
    for (u32 i = 0u; i < count; i++) {
        if (MtlGfx_auxPoolAt(ctx, i).pointer == auxPool.pointer) {
            for (u32 j = i; j + 1u < count; j++)
                MtlGfx_setAuxPoolAt(ctx, j, MtlGfx_auxPoolAt(ctx, j + 1u));

            ImagePool empty;
            empty.id = 0u;
            empty.pointer = nullptr;
            MtlGfx_setAuxPoolAt(ctx, count - 1u, empty);
            MtlGfx_setAuxPoolCount(ctx, count - 1u);
            return;
        }
    }
}

static bool mtlWaitBounded(MtlGraphicsContext *ctx, id<MTLCommandBuffer> cmd)
{
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    dispatch_retain(sem);
    [cmd addCompletedHandler:^(id<MTLCommandBuffer> completed) {
        (discard) completed;
        dispatch_semaphore_signal(sem);
        dispatch_release(sem);
    }];
    [cmd commit];
    dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (i64) FENCE_WAIT_TIMEOUT_NS);
    i64 waited = (i64) dispatch_semaphore_wait(sem, deadline);
    dispatch_release(sem);
    if (waited != 0)
        return false;

    if (cmd.status != MTLCommandBufferStatusCompleted) {
        if (cmd.error != nil && cmd.error.code == MTL_ERR_DEVICE_REMOVED) {
            bool *lost = MtlGfx_deviceLostPtr(ctx);
            *lost = true;
        }
        return false;
    }
    return true;
}

static fn mtlDispatch2D(id<MTLComputeCommandEncoder> enc,
                        id<MTLComputePipelineState> pipe,
                        u32 width, u32 height)
{
    NSUInteger tw = pipe.threadExecutionWidth;
    if (tw == 0u)
        tw = 16u;

    NSUInteger th = pipe.maxTotalThreadsPerThreadgroup / tw;
    if (th == 0u)
        th = 1u;

    if (th > 16u)
        th = 16u;

    MTLSize grid = MTLSizeMake((NSUInteger) width, (NSUInteger) height, 1u);
    MTLSize group = MTLSizeMake(tw, th, 1u);
    [enc dispatchThreads:grid threadsPerThreadgroup:group];
}

static id<MTLTexture> mtlEnsureRenderTexture(MtlGraphicsContext *ctx, u32 width, u32 height)
{
    if (width == 0u || height == 0u)
        return nil;

    id<MTLTexture> tex = MtlGfx_renderTex(ctx);
    u32 curW = MtlGfx_renderTexW(ctx);
    u32 curH = MtlGfx_renderTexH(ctx);
    if (tex != nil && curW >= width && curH >= height) {
        MTLPurgeableState prev = [tex setPurgeableState:MTLPurgeableStateNonVolatile];
        if (prev != MTLPurgeableStateEmpty)
            return tex;
    }

    u32 allocW = width > curW ? width : curW;
    u32 allocH = height > curH ? height : curH;
    if (tex != nil)
        [tex release];

    MTLTextureDescriptor *desc = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB
                                     width:(NSUInteger) allocW
                                    height:(NSUInteger) allocH
                                 mipmapped:NO];
    desc.storageMode = MTLStorageModePrivate;
    desc.usage = MTLTextureUsageRenderTarget;
    id<MTLTexture> created = [MtlGfx_device(ctx) newTextureWithDescriptor:desc];
    if (created == nil) {
        MtlGfx_setRenderTex(ctx, nil, 0u, 0u);
        return nil;
    }

    MtlGfx_setRenderTex(ctx, created, allocW, allocH);
    return created;
}

static id<MTLTexture> mtlEnsureDepthTexture(MtlGraphicsContext *ctx, u32 width, u32 height)
{
    if (width == 0u || height == 0u)
        return nil;

    id<MTLTexture> tex = MtlGfx_depthTex(ctx);
    u32 curW = MtlGfx_depthTexW(ctx);
    u32 curH = MtlGfx_depthTexH(ctx);
    if (tex != nil && curW >= width && curH >= height)
        return tex;

    u32 allocW = width > curW ? width : curW;
    u32 allocH = height > curH ? height : curH;
    if (tex != nil)
        [tex release];

    MTLTextureDescriptor *desc = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float
                                     width:(NSUInteger) allocW
                                    height:(NSUInteger) allocH
                                 mipmapped:NO];
    desc.storageMode = MTLStorageModePrivate;
    desc.usage = MTLTextureUsageRenderTarget;
    id<MTLTexture> created = [MtlGfx_device(ctx) newTextureWithDescriptor:desc];
    if (created == nil) {
        MtlGfx_setDepthTex(ctx, nil, 0u, 0u);
        return nil;
    }

    MtlGfx_setDepthTex(ctx, created, allocW, allocH);
    return created;
}

static bool mtlEncodeClear(MtlGraphicsContext *ctx, ImagePool pool,
                           id<MTLCommandBuffer> cmdBuf, GraphicsCommand cmd)
{
    Image dst = cmd.target;
    if (!Image_isGraphics(&dst) || !Image_isValid(&dst) || cmd.targetData == 0u)
        return false;

    if (PixelFormat_bytesPerPixel(dst.format) != 4u)
        return false;

    GraphicsRect bounds = GraphicsRect_4(0, 0, (i32) dst.width, (i32) dst.height);
    GraphicsRect clip = GraphicsRect_isEmpty(cmd.scissor)
        ? bounds
        : GraphicsRect_intersect(bounds, cmd.scissor);
    if (GraphicsRect_isEmpty(clip))
        return true;

    id<MTLBuffer> dstBuf = nil;
    bytes dstOff = 0u;
    if (!mtlResolveBuffer(ctx, pool, cmd.targetData, Image_byteSize(&dst), &dstBuf, &dstOff))
        return false;

    MtlClearUniform u;
    memset(&u, 0, sizeof(MtlClearUniform));
    u.strideBytes = dst.strideBytes;
    u.x0 = clip.x0;
    u.y0 = clip.y0;
    u.x1 = clip.x1;
    u.y1 = clip.y1;
    u.rgba = cmd.clearColorRGBA;

    id<MTLComputeCommandEncoder> enc = [cmdBuf computeCommandEncoder];
    if (enc == nil)
        return false;

    id<MTLComputePipelineState> pipe = MtlGfx_clearPipe(ctx);
    [enc setComputePipelineState:pipe];
    [enc setBuffer:dstBuf offset:(NSUInteger) dstOff atIndex:0];
    [enc setBytes:&u length:sizeof u atIndex:1];
    mtlDispatch2D(enc, pipe, GraphicsRect_width(clip), GraphicsRect_height(clip));
    [enc endEncoding];
    return true;
}

static bool mtlEncodeCopy(MtlGraphicsContext *ctx, ImagePool pool,
                          id<MTLCommandBuffer> cmdBuf, GraphicsCommand cmd)
{
    Image dst = cmd.target;
    Image src = cmd.source;
    if (!Image_isGraphics(&dst) || !Image_isValid(&dst) || cmd.targetData == 0u)
        return false;

    if (!Image_isValid(&src))
        return false;

    if (dst.format != src.format)
        return false;

    u32 bpp = PixelFormat_bytesPerPixel(dst.format);
    if (bpp == 0u)
        return false;

    GraphicsRect dstBounds = GraphicsRect_4(0, 0, (i32) dst.width, (i32) dst.height);
    GraphicsRect placed = GraphicsRect_4(cmd.dstX, cmd.dstY,
                                         cmd.dstX + (i32) src.width,
                                         cmd.dstY + (i32) src.height);
    GraphicsRect clip = GraphicsRect_intersect(dstBounds, placed);
    if (!GraphicsRect_isEmpty(cmd.scissor))
        clip = GraphicsRect_intersect(clip, cmd.scissor);

    if (GraphicsRect_isEmpty(clip))
        return true;

    id<MTLBuffer> dstBuf = nil;
    bytes dstOff = 0u;
    if (!mtlResolveBuffer(ctx, pool, cmd.targetData, Image_byteSize(&dst), &dstBuf, &dstOff))
        return false;

    MtlCopyUniform u;
    memset(&u, 0, sizeof(MtlCopyUniform));
    u.dstStrideBytes = dst.strideBytes;
    u.srcStrideBytes = src.strideBytes;
    u.bpp = bpp;
    u.dstX0 = clip.x0;
    u.dstY0 = clip.y0;
    u.srcX0 = clip.x0 - cmd.dstX;
    u.srcY0 = clip.y0 - cmd.dstY;
    u.copyW = GraphicsRect_width(clip);
    u.copyH = GraphicsRect_height(clip);

    if (Image_isBacking(&src)) {
        id<MTLTexture> p0 = nil;
        id<MTLTexture> p1 = nil;
        PixelFormat bFmt = PIXEL_FORMAT_RGBA8_UNORM;
        if (!mtlResolveBacking(ctx, cmd.sourceBackingSlot, &p0, &p1, &bFmt))
            return false;

        id<MTLComputeCommandEncoder> enc = [cmdBuf computeCommandEncoder];
        if (enc == nil)
            return false;

        if (bFmt == PIXEL_FORMAT_NV12 && p1 != nil) {
            id<MTLComputePipelineState> pipe = MtlGfx_copyBackingNv12Pipe(ctx);
            [enc setComputePipelineState:pipe];
            [enc setBuffer:dstBuf offset:(NSUInteger) dstOff atIndex:0];
            [enc setTexture:p0 atIndex:0];
            [enc setTexture:p1 atIndex:1];
            [enc setBytes:&u length:sizeof u atIndex:1];
            mtlDispatch2D(enc, pipe, u.copyW, u.copyH);
        } else {
            id<MTLComputePipelineState> pipe = MtlGfx_copyBackingRgbaPipe(ctx);
            [enc setComputePipelineState:pipe];
            [enc setBuffer:dstBuf offset:(NSUInteger) dstOff atIndex:0];
            [enc setTexture:p0 atIndex:0];
            [enc setBytes:&u length:sizeof u atIndex:1];
            mtlDispatch2D(enc, pipe, u.copyW, u.copyH);
        }
        [enc endEncoding];
        return true;
    }

    id<MTLBuffer> srcBuf = nil;
    bytes srcOff = 0u;
    if (!mtlResolveBuffer(ctx, pool, cmd.sourceData, Image_byteSize(&src), &srcBuf, &srcOff))
        return false;

    id<MTLComputeCommandEncoder> enc = [cmdBuf computeCommandEncoder];
    if (enc == nil)
        return false;

    id<MTLComputePipelineState> pipe = MtlGfx_copyPipe(ctx);
    [enc setComputePipelineState:pipe];
    [enc setBuffer:dstBuf offset:(NSUInteger) dstOff atIndex:0];
    [enc setBuffer:srcBuf offset:(NSUInteger) srcOff atIndex:1];
    [enc setBytes:&u length:sizeof u atIndex:2];
    mtlDispatch2D(enc, pipe, u.copyW, u.copyH);
    [enc endEncoding];
    return true;
}

static bool mtlEncodeDispatch(MtlGraphicsContext *ctx, ImagePool pool,
                              id<MTLCommandBuffer> cmdBuf, GraphicsCommand cmd)
{
    if (cmd.shaderId == 0u || cmd.shaderId > MtlGfx_customCount(ctx))
        return false;

    id<MTLComputePipelineState> pipe = MtlGfx_customPipeAt(ctx, cmd.shaderId - 1u);
    if (pipe == nil)
        return false;

    id<MTLComputeCommandEncoder> enc = [cmdBuf computeCommandEncoder];
    if (enc == nil)
        return false;

    [enc setComputePipelineState:pipe];

    if (Image_isGraphics(&cmd.target) && Image_isValid(&cmd.target)) {
        id<MTLBuffer> dstBuf = nil;
        bytes dstOff = 0u;
        if (!mtlResolveBuffer(ctx, pool, cmd.targetData, Image_byteSize(&cmd.target), &dstBuf, &dstOff)) {
            [enc endEncoding];
            return false;
        }
        [enc setBuffer:dstBuf offset:(NSUInteger) dstOff atIndex:0];
    }
    if (Image_isGraphics(&cmd.source) && Image_isValid(&cmd.source)) {
        id<MTLBuffer> srcBuf = nil;
        bytes srcOff = 0u;
        if (!mtlResolveBuffer(ctx, pool, cmd.sourceData, Image_byteSize(&cmd.source), &srcBuf, &srcOff)) {
            [enc endEncoding];
            return false;
        }
        [enc setBuffer:srcBuf offset:(NSUInteger) srcOff atIndex:1];
    } else if (Image_isBacking(&cmd.source) && Image_isValid(&cmd.source)) {
        id<MTLTexture> p0 = nil;
        id<MTLTexture> p1 = nil;
        PixelFormat bFmt = PIXEL_FORMAT_RGBA8_UNORM;
        if (!mtlResolveBacking(ctx, cmd.sourceBackingSlot, &p0, &p1, &bFmt)) {
            [enc endEncoding];
            return false;
        }
        [enc setTexture:p0 atIndex:0];
        [enc setTexture:(p1 != nil ? p1 : MtlGfx_dummyTex(ctx)) atIndex:1];
    }
    if (cmd.uniformAddr != 0u && cmd.uniformBytes > 0u) {
        id<MTLBuffer> uBuf = nil;
        bytes uOff = 0u;
        if (!mtlResolveBuffer(ctx, pool, cmd.uniformAddr, cmd.uniformBytes, &uBuf, &uOff)) {
            [enc endEncoding];
            return false;
        }
        [enc setBuffer:uBuf offset:(NSUInteger) uOff atIndex:2];
    }
    mtlDispatch2D(enc, pipe, cmd.gridX, cmd.gridY);
    [enc endEncoding];
    return true;
}

static fn mtlDrainPendingPresent(MtlGraphicsContext *ctx)
{
    if (ctx == nullptr)
        return;

    id<MTLCommandBuffer> pending = MtlGfx_pendingPresent(ctx);
    if (pending == nil)
        return;

    [pending waitUntilCompleted];
    [pending release];
    MtlGfx_setPendingPresent(ctx, nil);
}

static bool mtlSameTarget(GraphicsCommand a, GraphicsCommand b)
{
    return a.targetData == b.targetData &&
           a.target.width == b.target.width &&
           a.target.height == b.target.height &&
           a.target.strideBytes == b.target.strideBytes;
}

static bool mtlBindDrawSource(MtlGraphicsContext *ctx, ImagePool pool,
                              id<MTLRenderCommandEncoder> enc, GraphicsCommand cmd)
{
    if (!Image_isValid(&cmd.source))
        return true;

    if (Image_isGraphics(&cmd.source)) {
        id<MTLBuffer> srcBuf = nil;
        bytes srcOff = 0u;
        if (!mtlResolveBuffer(ctx, pool, cmd.sourceData, Image_byteSize(&cmd.source), &srcBuf, &srcOff))
            return false;

        [enc setFragmentBuffer:srcBuf offset:(NSUInteger) srcOff atIndex:2];
        id<MTLTexture> dummy = MtlGfx_dummyTex(ctx);
        if (dummy != nil) {
            [enc setFragmentTexture:dummy atIndex:0];
            [enc setFragmentTexture:dummy atIndex:1];
        }
        return true;
    }

    if (Image_isBacking(&cmd.source)) {
        id<MTLTexture> p0 = nil;
        id<MTLTexture> p1 = nil;
        PixelFormat bFmt = PIXEL_FORMAT_RGBA8_UNORM;
        if (!mtlResolveBacking(ctx, cmd.sourceBackingSlot, &p0, &p1, &bFmt))
            return false;

        id<MTLBuffer> dummyB = MtlGfx_dummyBuf(ctx);
        if (dummyB != nil)
            [enc setFragmentBuffer:dummyB offset:0u atIndex:2];

        [enc setFragmentTexture:p0 atIndex:0];
        [enc setFragmentTexture:(p1 != nil ? p1 : MtlGfx_dummyTex(ctx)) atIndex:1];
        return true;
    }
    return false;
}

static bool mtlEncodeDrawRun(MtlGraphicsContext *ctx, ImagePool pool,
                             id<MTLCommandBuffer> cmdBuf,
                             const GraphicsCommand *cmds, u32 count,
                             u32 startIdx, u32 *outEndIdx)
{
    GraphicsCommand first = cmds[startIdx];
    Image dst = first.target;
    if (!Image_isGraphics(&dst) || !Image_isValid(&dst) || first.targetData == 0u)
        return false;

    u32 runEnd = startIdx + 1u;
    while (runEnd < count && cmds[runEnd].kind == GRAPHICS_CMD_DRAW &&
           mtlSameTarget(first, cmds[runEnd])) {
        runEnd++;
    }

    id<MTLBuffer> dstBuf = nil;
    bytes dstOff = 0u;
    if (!mtlResolveBuffer(ctx, pool, first.targetData, Image_byteSize(&dst), &dstBuf, &dstOff))
        return false;

    id<MTLTexture> tex = mtlEnsureRenderTexture(ctx, dst.width, dst.height);
    if (tex == nil)
        return false;

    MTLSize texSize = MTLSizeMake((NSUInteger) dst.width, (NSUInteger) dst.height, 1u);
    MTLOrigin zeroOrigin = MTLOriginMake(0u, 0u, 0u);
    NSUInteger imgBytes = (NSUInteger) Image_byteSize(&dst);

    id<MTLBlitCommandEncoder> blitIn = [cmdBuf blitCommandEncoder];
    if (blitIn == nil)
        return false;

    [blitIn copyFromBuffer:dstBuf
              sourceOffset:(NSUInteger) dstOff
         sourceBytesPerRow:(NSUInteger) dst.strideBytes
       sourceBytesPerImage:imgBytes
                sourceSize:texSize
                 toTexture:tex
          destinationSlice:0u
          destinationLevel:0u
         destinationOrigin:zeroOrigin];
    [blitIn endEncoding];

    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = tex;
    pass.colorAttachments[0].loadAction = MTLLoadActionLoad;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;

    id<MTLRenderCommandEncoder> enc = [cmdBuf renderCommandEncoderWithDescriptor:pass];
    if (enc == nil)
        return false;

    MTLViewport vp;
    vp.originX = 0.0;
    vp.originY = 0.0;
    vp.width = (d64) dst.width;
    vp.height = (d64) dst.height;
    vp.znear = 0.0;
    vp.zfar = 1.0;
    [enc setViewport:vp];

    GraphicsRect bounds = GraphicsRect_4(0, 0, (i32) dst.width, (i32) dst.height);
    MTLScissorRect fullScissor;
    fullScissor.x = 0u;
    fullScissor.y = 0u;
    fullScissor.width = (NSUInteger) dst.width;
    fullScissor.height = (NSUInteger) dst.height;
    id<MTLRenderPipelineState> boundPipe = nil;

    for (u32 j = startIdx; j < runEnd; j++) {
        GraphicsCommand cmd = cmds[j];
        if (cmd.shaderId == 0u || cmd.shaderId > MtlGfx_customCount(ctx) || cmd.drawCount == 0u) {
            [enc endEncoding];
            return false;
        }
        id<MTLRenderPipelineState> pipe = MtlGfx_renderPipeAt(ctx, cmd.shaderId - 1u);
        if (pipe == nil) {
            [enc endEncoding];
            return false;
        }
        id<MTLBuffer> instBuf = nil;
        bytes instOff = 0u;
        if (!mtlResolveBuffer(ctx, pool, cmd.vertexAddr, 1u, &instBuf, &instOff)) {
            [enc endEncoding];
            return false;
        }
        id<MTLBuffer> uBuf = nil;
        bytes uOff = 0u;
        if (cmd.uniformAddr != 0u && cmd.uniformBytes > 0u) {
            if (!mtlResolveBuffer(ctx, pool, cmd.uniformAddr, cmd.uniformBytes, &uBuf, &uOff)) {
                [enc endEncoding];
                return false;
            }
        }
        if (!GraphicsRect_isEmpty(cmd.scissor)) {
            GraphicsRect clip = GraphicsRect_intersect(bounds, cmd.scissor);
            if (GraphicsRect_isEmpty(clip))
                continue;

            MTLScissorRect sr;
            sr.x = (NSUInteger) clip.x0;
            sr.y = (NSUInteger) clip.y0;
            sr.width = (NSUInteger) GraphicsRect_width(clip);
            sr.height = (NSUInteger) GraphicsRect_height(clip);
            [enc setScissorRect:sr];
        } else {
            [enc setScissorRect:fullScissor];
        }
        if (pipe != boundPipe) {
            [enc setRenderPipelineState:pipe];
            boundPipe = pipe;
        }
        [enc setVertexBuffer:instBuf offset:(NSUInteger) instOff atIndex:0];
        [enc setFragmentBuffer:instBuf offset:(NSUInteger) instOff atIndex:0];
        if (uBuf != nil) {
            [enc setVertexBuffer:uBuf offset:(NSUInteger) uOff atIndex:1];
            [enc setFragmentBuffer:uBuf offset:(NSUInteger) uOff atIndex:1];
        }
        if (!mtlBindDrawSource(ctx, pool, enc, cmd)) {
            [enc endEncoding];
            return false;
        }
        [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip
                vertexStart:0u
                vertexCount:4u
              instanceCount:(NSUInteger) cmd.drawCount];
    }
    [enc endEncoding];

    id<MTLBlitCommandEncoder> blitOut = [cmdBuf blitCommandEncoder];
    if (blitOut == nil)
        return false;

    [blitOut copyFromTexture:tex
                 sourceSlice:0u
                 sourceLevel:0u
                sourceOrigin:zeroOrigin
                  sourceSize:texSize
                    toBuffer:dstBuf
           destinationOffset:(NSUInteger) dstOff
      destinationBytesPerRow:(NSUInteger) dst.strideBytes
    destinationBytesPerImage:imgBytes];
    [blitOut endEncoding];
    *outEndIdx = runEnd;
    return true;
}

static MTLClearColor mtlClearColorFromRGBA(u32 rgba);

static bool mtlEncodeMeshDrawRun(MtlGraphicsContext *ctx, ImagePool pool,
                                 id<MTLCommandBuffer> cmdBuf,
                                 const GraphicsCommand *cmds, u32 count,
                                 u32 startIdx, bool hasClearColor, u32 clearRGBA,
                                 u32 *outEndIdx)
{
    GraphicsCommand first = cmds[startIdx];
    Image dst = first.target;
    if (!Image_isGraphics(&dst) || !Image_isValid(&dst) || first.targetData == 0u)
        return false;

    u32 runEnd = startIdx + 1u;
    while (runEnd < count && cmds[runEnd].kind == GRAPHICS_CMD_DRAW_MESH &&
           mtlSameTarget(first, cmds[runEnd])) {
        runEnd++;
    }

    bool noColor = (first.meshFlags & GRAPHICS_MESH_NO_COLOR) != 0u;
    id<MTLBuffer> dstBuf = nil;
    bytes dstOff = 0u;
    if (!noColor) {
        if (!mtlResolveBuffer(ctx, pool, first.targetData, Image_byteSize(&dst), &dstBuf, &dstOff))
            return false;
    }

    id<MTLTexture> tex = mtlEnsureRenderTexture(ctx, dst.width, dst.height);
    id<MTLTexture> depthTex = mtlEnsureDepthTexture(ctx, dst.width, dst.height);
    if (tex == nil || depthTex == nil)
        return false;

    MTLSize texSize = MTLSizeMake((NSUInteger) dst.width, (NSUInteger) dst.height, 1u);
    MTLOrigin zeroOrigin = MTLOriginMake(0u, 0u, 0u);
    NSUInteger imgBytes = (NSUInteger) Image_byteSize(&dst);

    if (!noColor && !hasClearColor) {
        id<MTLBlitCommandEncoder> blitIn = [cmdBuf blitCommandEncoder];
        if (blitIn == nil)
            return false;

        [blitIn copyFromBuffer:dstBuf
                  sourceOffset:(NSUInteger) dstOff
             sourceBytesPerRow:(NSUInteger) dst.strideBytes
           sourceBytesPerImage:imgBytes
                    sourceSize:texSize
                     toTexture:tex
              destinationSlice:0u
              destinationLevel:0u
             destinationOrigin:zeroOrigin];
        [blitIn endEncoding];
    }

    bool clearDepth = (first.meshFlags & GRAPHICS_MESH_CLEAR_DEPTH) != 0u;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = tex;
    if (noColor) {
        pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
        pass.colorAttachments[0].storeAction = MTLStoreActionDontCare;
    } else if (hasClearColor) {
        pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        pass.colorAttachments[0].clearColor = mtlClearColorFromRGBA(clearRGBA);
    } else {
        pass.colorAttachments[0].loadAction = MTLLoadActionLoad;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    }
    pass.depthAttachment.texture = depthTex;
    pass.depthAttachment.loadAction = clearDepth ? MTLLoadActionClear : MTLLoadActionLoad;
    pass.depthAttachment.storeAction = noColor ? MTLStoreActionDontCare : MTLStoreActionStore;
    pass.depthAttachment.clearDepth = 1.0;

    id<MTLRenderCommandEncoder> enc = [cmdBuf renderCommandEncoderWithDescriptor:pass];
    if (enc == nil)
        return false;

    MTLViewport vp;
    vp.originX = 0.0;
    vp.originY = 0.0;
    vp.width = (d64) dst.width;
    vp.height = (d64) dst.height;
    vp.znear = 0.0;
    vp.zfar = 1.0;
    [enc setViewport:vp];

    GraphicsRect bounds = GraphicsRect_4(0, 0, (i32) dst.width, (i32) dst.height);
    MTLScissorRect fullScissor;
    fullScissor.x = 0u;
    fullScissor.y = 0u;
    fullScissor.width = (NSUInteger) dst.width;
    fullScissor.height = (NSUInteger) dst.height;
    id<MTLRenderPipelineState> boundPipe = nil;

    for (u32 j = startIdx; j < runEnd; j++) {
        GraphicsCommand cmd = cmds[j];
        if (cmd.shaderId == 0u || cmd.shaderId > MtlGfx_customCount(ctx)) {
            [enc endEncoding];
            return false;
        }
        id<MTLRenderPipelineState> pipe = MtlGfx_meshRenderPipeAt(ctx, cmd.shaderId - 1u);
        if (pipe == nil) {
            [enc endEncoding];
            return false;
        }
        id<MTLBuffer> vBuf = nil;
        bytes vOff = 0u;
        if (!mtlResolveBuffer(ctx, pool, cmd.vertexAddr, 1u, &vBuf, &vOff)) {
            [enc endEncoding];
            return false;
        }
        id<MTLBuffer> uBuf = nil;
        bytes uOff = 0u;
        if (cmd.uniformAddr != 0u && cmd.uniformBytes > 0u) {
            if (!mtlResolveBuffer(ctx, pool, cmd.uniformAddr, cmd.uniformBytes, &uBuf, &uOff)) {
                [enc endEncoding];
                return false;
            }
        }
        id<MTLBuffer> aBuf = nil;
        bytes aOff = 0u;
        if (cmd.auxAddr != 0u && cmd.auxBytes > 0u) {
            if (!mtlResolveBuffer(ctx, pool, cmd.auxAddr, cmd.auxBytes, &aBuf, &aOff)) {
                [enc endEncoding];
                return false;
            }
        }
        if (!GraphicsRect_isEmpty(cmd.scissor)) {
            GraphicsRect clip = GraphicsRect_intersect(bounds, cmd.scissor);
            if (GraphicsRect_isEmpty(clip))
                continue;

            MTLScissorRect sr;
            sr.x = (NSUInteger) clip.x0;
            sr.y = (NSUInteger) clip.y0;
            sr.width = (NSUInteger) GraphicsRect_width(clip);
            sr.height = (NSUInteger) GraphicsRect_height(clip);
            [enc setScissorRect:sr];
        } else {
            [enc setScissorRect:fullScissor];
        }
        if (pipe != boundPipe) {
            [enc setRenderPipelineState:pipe];
            boundPipe = pipe;
        }
        if ((cmd.meshFlags & GRAPHICS_MESH_DEPTH_WRITE) != 0u) {
            [enc setDepthStencilState:MtlGfx_depthStateRW(ctx)];
        } else if ((cmd.meshFlags & GRAPHICS_MESH_DEPTH_TEST) != 0u) {
            [enc setDepthStencilState:MtlGfx_depthStateRO(ctx)];
        }
        [enc setCullMode:((cmd.meshFlags & GRAPHICS_MESH_CULL_BACK) != 0u) ? MTLCullModeBack : MTLCullModeNone];
        [enc setFrontFacingWinding:MTLWindingCounterClockwise];
        [enc setTriangleFillMode:((cmd.meshFlags & GRAPHICS_MESH_WIREFRAME) != 0u) ? MTLTriangleFillModeLines : MTLTriangleFillModeFill];
        [enc setVertexBuffer:vBuf offset:(NSUInteger) vOff atIndex:0];
        if (uBuf != nil) {
            [enc setVertexBuffer:uBuf offset:(NSUInteger) uOff atIndex:1];
            [enc setFragmentBuffer:uBuf offset:(NSUInteger) uOff atIndex:1];
        }
        if (aBuf != nil) {
            [enc setVertexBuffer:aBuf offset:(NSUInteger) aOff atIndex:2];
            [enc setFragmentBuffer:aBuf offset:(NSUInteger) aOff atIndex:2];
        }
        if (cmd.indexAddr != 0u && cmd.indexCount > 0u) {
            id<MTLBuffer> iBuf = nil;
            bytes iOff = 0u;
            if (!mtlResolveBuffer(ctx, pool, cmd.indexAddr, (bytes) cmd.indexCount * sizeof(u32), &iBuf, &iOff)) {
                [enc endEncoding];
                return false;
            }
            [enc drawIndexedPrimitives:MTLPrimitiveTypeTriangle
                            indexCount:(NSUInteger) cmd.indexCount
                             indexType:MTLIndexTypeUInt32
                           indexBuffer:iBuf
                     indexBufferOffset:(NSUInteger) iOff];
        } else if (cmd.vertexCount > 0u) {
            [enc drawPrimitives:MTLPrimitiveTypeTriangle
                    vertexStart:0u
                    vertexCount:(NSUInteger) cmd.vertexCount];
        }
    }
    [enc endEncoding];

    if (!noColor) {
        id<MTLBlitCommandEncoder> blitOut = [cmdBuf blitCommandEncoder];
        if (blitOut == nil)
            return false;

        [blitOut copyFromTexture:tex
                     sourceSlice:0u
                     sourceLevel:0u
                    sourceOrigin:zeroOrigin
                      sourceSize:texSize
                        toBuffer:dstBuf
               destinationOffset:(NSUInteger) dstOff
          destinationBytesPerRow:(NSUInteger) dst.strideBytes
        destinationBytesPerImage:imgBytes];
        [blitOut endEncoding];
    }
    *outEndIdx = runEnd;
    return true;
}

static bool mtlEncodeCommandList(MtlGraphicsContext *ctx, ImagePool pool,
                                 id<MTLCommandBuffer> cmdBuf,
                                 const GraphicsCommand *cmds, u32 count)
{
    for (u32 i = 0u; i < count; i++) {
        GraphicsCommand c = cmds[i];
        switch (c.kind) {
            case GRAPHICS_CMD_CLEAR:
                if (i + 1u < count && cmds[i + 1u].kind == GRAPHICS_CMD_DRAW_MESH &&
                    mtlSameTarget(c, cmds[i + 1u]) && GraphicsRect_isEmpty(c.scissor)) {
                    u32 runEnd = i + 2u;
                    if (!mtlEncodeMeshDrawRun(ctx, pool, cmdBuf, cmds, count, i + 1u,
                                              true, c.clearColorRGBA, &runEnd)) {
                        return false;
                    }
                    i = runEnd - 1u;
                    break;
                }
                if (!mtlEncodeClear(ctx, pool, cmdBuf, c))
                    return false;
                break;
            case GRAPHICS_CMD_COPY:
                if (!mtlEncodeCopy(ctx, pool, cmdBuf, c))
                    return false;
                break;
            case GRAPHICS_CMD_DISPATCH:
                if (!mtlEncodeDispatch(ctx, pool, cmdBuf, c))
                    return false;
                break;
            case GRAPHICS_CMD_DRAW: {
                u32 runEnd = i + 1u;
                if (!mtlEncodeDrawRun(ctx, pool, cmdBuf, cmds, count, i, &runEnd))
                    return false;
                i = runEnd - 1u;
                break;
            }
            case GRAPHICS_CMD_DRAW_MESH: {
                u32 runEnd = i + 1u;
                if (!mtlEncodeMeshDrawRun(ctx, pool, cmdBuf, cmds, count, i,
                                          false, 0u, &runEnd)) {
                    return false;
                }
                i = runEnd - 1u;
                break;
            }
            case GRAPHICS_CMD_PRESENT:
                break;
            default:
                return false;
        }
    }
    return true;
}

static bool mtlSubmitCommands(any context, ImagePool pool,
                              const GraphicsCommand *cmds, u32 count)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (ctx == nullptr || (pool.pointer == nullptr || pool.pointer == FREED))
        return false;

    if (!MtlGuard_check("mtlSubmitCommands", MtlGfx_device(ctx), MtlGfx_queue(ctx), MtlGfx_deviceLostPtr(ctx)))
        return false;

    if (count == 0u)
        return true;

    mtlDrainPendingPresent(ctx);

    @autoreleasepool {
        id<MTLCommandBuffer> cmdBuf = [MtlGfx_queue(ctx) commandBuffer];
        if (cmdBuf == nil)
            return false;

        if (!mtlEncodeCommandList(ctx, pool, cmdBuf, cmds, count))
            return false;

        bool done = mtlWaitBounded(ctx, cmdBuf);
        id<MTLTexture> rtex = MtlGfx_renderTex(ctx);
        if (rtex != nil)
            (discard) [rtex setPurgeableState:MTLPurgeableStateVolatile];

        return done;
    }
}

static bool mtlSubmitOnLane(any context, ImagePool pool, any gpuLane,
                            const GraphicsCommand *cmds, u32 count,
                            u64 signalValue,
                            fn (*onCompleted)(any ud, bool ok), any completedUd)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    MtlVThreadLane *lane = (MtlVThreadLane*) gpuLane;
    if (ctx == nullptr || (pool.pointer == nullptr || pool.pointer == FREED) || lane == nullptr)
        return false;

    id<MTLCommandQueue> laneQueue = MtlVThreadLane_queue(lane);
    id<MTLSharedEvent> laneEvent = MtlVThreadLane_event(lane);
    if (!MtlGuard_check("mtlSubmitOnLane", MtlGfx_device(ctx), laneQueue, MtlGfx_deviceLostPtr(ctx)))
        return false;

    @autoreleasepool {
        id<MTLCommandBuffer> cmdBuf = [laneQueue commandBuffer];
        if (cmdBuf == nil)
            return false;

        if (count > 0u && cmds != nullptr) {
            if (!mtlEncodeCommandList(ctx, pool, cmdBuf, cmds, count))
                return false;
        }

        if (signalValue > 0u && laneEvent != nil)
            [cmdBuf encodeSignalEvent:laneEvent value:signalValue];

        if (onCompleted != nullptr) {
            [cmdBuf addCompletedHandler:^(id<MTLCommandBuffer> completed) {
                bool ok = (completed.status == MTLCommandBufferStatusCompleted);
                onCompleted(completedUd, ok);
            }];
        }
        [cmdBuf commit];
        return true;
    }
}

static d64 mtlSrgbByteToLinear(u8 v)
{
    f32 c = (f32) v / 255.0f;
    f32 lin = c <= 0.04045f ? c / 12.92f : powf((c + 0.055f) / 1.055f, 2.4f);
    return (d64) lin;
}

static MTLClearColor mtlClearColorFromRGBA(u32 rgba)
{
    d64 a = (d64) ColorRGBA_alpha(rgba) / 255.0;
    return MTLClearColorMake(
        mtlSrgbByteToLinear(ColorRGBA_red(rgba)) * a,
        mtlSrgbByteToLinear(ColorRGBA_green(rgba)) * a,
        mtlSrgbByteToLinear(ColorRGBA_blue(rgba)) * a,
        a);
}



/**
 * Restrict a render pass to the active viewport inside the screen-sized
 * surface so a resize step never clears or stores the off-window remainder.
 * Metal requires the constraint to be no larger than the attachment, so it is
 * clamped to the texture extent.
 * @param pass      render pass descriptor already carrying its color attachment
 * @param tex       color attachment texture
 * @param viewportW active viewport width in pixels
 * @param viewportH active viewport height in pixels
 */
static fn mtlConstrainRenderTarget(MTLRenderPassDescriptor *pass, id<MTLTexture> tex,
                                   u32 viewportW, u32 viewportH)
{
    NSUInteger w = (NSUInteger) viewportW;
    NSUInteger h = (NSUInteger) viewportH;
    if (w == 0u || h == 0u)
        return;

    if (w > [tex width])
        w = [tex width];

    if (h > [tex height])
        h = [tex height];

    pass.renderTargetWidth = w;
    pass.renderTargetHeight = h;
}

static bool mtlFlushSurfaceClear(id<MTLCommandBuffer> cmdBuf,
                                 id<MTLTexture> srgbView, u32 clearRGBA,
                                 u32 viewportW, u32 viewportH)
{
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = srgbView;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    pass.colorAttachments[0].clearColor = mtlClearColorFromRGBA(clearRGBA);
    mtlConstrainRenderTarget(pass, srgbView, viewportW, viewportH);
    id<MTLRenderCommandEncoder> enc = [cmdBuf renderCommandEncoderWithDescriptor:pass];
    if (enc == nil)
        return false;

    [enc endEncoding];
    return true;
}

static bool mtlEncodeSurfaceCopy(MtlGraphicsContext *ctx, ImagePool pool,
                                 id<MTLCommandBuffer> cmdBuf, id<MTLTexture> rawTex,
                                 u32 viewportW, u32 viewportH, GraphicsCommand cmd)
{
    Image src = cmd.source;
    if (!Image_isValid(&src))
        return false;

    GraphicsRect dstBounds = GraphicsRect_4(0, 0, (i32) viewportW, (i32) viewportH);
    GraphicsRect placed = GraphicsRect_4(cmd.dstX, cmd.dstY,
                                         cmd.dstX + (i32) src.width,
                                         cmd.dstY + (i32) src.height);
    GraphicsRect clip = GraphicsRect_intersect(dstBounds, placed);
    if (!GraphicsRect_isEmpty(cmd.scissor))
        clip = GraphicsRect_intersect(clip, cmd.scissor);

    if (GraphicsRect_isEmpty(clip))
        return true;

    if (Image_isBacking(&src)) {
        id<MTLTexture> p0 = nil;
        id<MTLTexture> p1 = nil;
        PixelFormat bFmt = PIXEL_FORMAT_RGBA8_UNORM;
        if (!mtlResolveBacking(ctx, cmd.sourceBackingSlot, &p0, &p1, &bFmt))
            return false;

        MtlPresentUniform pu;
        memset(&pu, 0, sizeof(MtlPresentUniform));
        pu.srcWidth = src.width;
        pu.srcHeight = src.height;
        pu.srcStrideBytes = src.strideBytes;
        pu.dstWidth = viewportW;
        pu.dstHeight = viewportH;
        pu.linearize = MtlGfx_presentIsHdr(ctx) ? 1u : 0u;

        id<MTLComputeCommandEncoder> enc = [cmdBuf computeCommandEncoder];
        if (enc == nil)
            return false;

        if (bFmt == PIXEL_FORMAT_NV12 && p1 != nil) {
            id<MTLComputePipelineState> pipe = MtlGfx_presentBackingNv12Pipe(ctx);
            [enc setComputePipelineState:pipe];
            [enc setTexture:p0 atIndex:0];
            [enc setTexture:p1 atIndex:1];
            [enc setTexture:rawTex atIndex:2];
            [enc setBytes:&pu length:sizeof pu atIndex:0];
            mtlDispatch2D(enc, pipe, pu.dstWidth, pu.dstHeight);
        } else {
            id<MTLComputePipelineState> pipe = MtlGfx_presentBackingRgbaPipe(ctx);
            [enc setComputePipelineState:pipe];
            [enc setTexture:p0 atIndex:0];
            [enc setTexture:rawTex atIndex:1];
            [enc setBytes:&pu length:sizeof pu atIndex:0];
            mtlDispatch2D(enc, pipe, pu.dstWidth, pu.dstHeight);
        }
        [enc endEncoding];
        return true;
    }

    if (PixelFormat_bytesPerPixel(src.format) != 4u)
        return false;

    id<MTLBuffer> srcBuf = nil;
    bytes srcOff = 0u;
    if (!mtlResolveBuffer(ctx, pool, cmd.sourceData, Image_byteSize(&src), &srcBuf, &srcOff))
        return false;

    MtlCopyUniform u;
    memset(&u, 0, sizeof(MtlCopyUniform));
    u.dstStrideBytes = 0u;
    u.srcStrideBytes = src.strideBytes;
    u.bpp = 4u;
    u.dstX0 = clip.x0;
    u.dstY0 = clip.y0;
    u.srcX0 = clip.x0 - cmd.dstX;
    u.srcY0 = clip.y0 - cmd.dstY;
    u.copyW = GraphicsRect_width(clip);
    u.copyH = GraphicsRect_height(clip);

    id<MTLComputeCommandEncoder> enc = [cmdBuf computeCommandEncoder];
    if (enc == nil)
        return false;

    id<MTLComputePipelineState> pipe = MtlGfx_copyToTexPipe(ctx);
    [enc setComputePipelineState:pipe];
    [enc setBuffer:srcBuf offset:(NSUInteger) srcOff atIndex:0];
    [enc setTexture:rawTex atIndex:0];
    [enc setBytes:&u length:sizeof u atIndex:1];
    mtlDispatch2D(enc, pipe, u.copyW, u.copyH);
    [enc endEncoding];
    return true;
}

static bool mtlEncodeSurfaceDrawRun(MtlGraphicsContext *ctx, ImagePool pool,
                                    id<MTLCommandBuffer> cmdBuf, id<MTLTexture> srgbView,
                                    u32 viewportW, u32 viewportH,
                                    bool hasClear, u32 clearRGBA,
                                    const GraphicsCommand *cmds, u32 count,
                                    u32 startIdx, u32 *outEndIdx)
{
    u32 runEnd = startIdx + 1u;
    while (runEnd < count && cmds[runEnd].kind == GRAPHICS_CMD_DRAW)
        runEnd++;

    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = srgbView;
    pass.colorAttachments[0].loadAction = hasClear ? MTLLoadActionClear : MTLLoadActionLoad;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    if (hasClear)
        pass.colorAttachments[0].clearColor = mtlClearColorFromRGBA(clearRGBA);

    mtlConstrainRenderTarget(pass, srgbView, viewportW, viewportH);

    id<MTLRenderCommandEncoder> enc = [cmdBuf renderCommandEncoderWithDescriptor:pass];
    if (enc == nil)
        return false;

    MTLViewport vp;
    vp.originX = 0.0;
    vp.originY = 0.0;
    vp.width = (d64) viewportW;
    vp.height = (d64) viewportH;
    vp.znear = 0.0;
    vp.zfar = 1.0;
    [enc setViewport:vp];

    GraphicsRect bounds = GraphicsRect_4(0, 0, (i32) viewportW, (i32) viewportH);
    MTLScissorRect fullScissor;
    fullScissor.x = 0u;
    fullScissor.y = 0u;
    fullScissor.width = (NSUInteger) viewportW;
    fullScissor.height = (NSUInteger) viewportH;
    id<MTLRenderPipelineState> boundPipe = nil;

    for (u32 j = startIdx; j < runEnd; j++) {
        GraphicsCommand cmd = cmds[j];
        if (cmd.shaderId == 0u || cmd.shaderId > MtlGfx_customCount(ctx) || cmd.drawCount == 0u) {
            [enc endEncoding];
            return false;
        }
        id<MTLRenderPipelineState> pipe = MtlGfx_presentIsHdr(ctx)
            ? MtlGfx_hdrSurfaceRenderPipeAt(ctx, cmd.shaderId - 1u)
            : MtlGfx_surfaceRenderPipeAt(ctx, cmd.shaderId - 1u);
        if (pipe == nil) {
            [enc endEncoding];
            return false;
        }
        id<MTLBuffer> instBuf = nil;
        bytes instOff = 0u;
        if (!mtlResolveBuffer(ctx, pool, cmd.vertexAddr, 1u, &instBuf, &instOff)) {
            [enc endEncoding];
            return false;
        }
        id<MTLBuffer> uBuf = nil;
        bytes uOff = 0u;
        if (cmd.uniformAddr != 0u && cmd.uniformBytes > 0u) {
            if (!mtlResolveBuffer(ctx, pool, cmd.uniformAddr, cmd.uniformBytes, &uBuf, &uOff)) {
                [enc endEncoding];
                return false;
            }
        }
        if (!GraphicsRect_isEmpty(cmd.scissor)) {
            GraphicsRect clip = GraphicsRect_intersect(bounds, cmd.scissor);
            if (GraphicsRect_isEmpty(clip))
                continue;

            MTLScissorRect sr;
            sr.x = (NSUInteger) clip.x0;
            sr.y = (NSUInteger) clip.y0;
            sr.width = (NSUInteger) GraphicsRect_width(clip);
            sr.height = (NSUInteger) GraphicsRect_height(clip);
            [enc setScissorRect:sr];
        } else {
            [enc setScissorRect:fullScissor];
        }
        if (pipe != boundPipe) {
            [enc setRenderPipelineState:pipe];
            boundPipe = pipe;
        }
        [enc setVertexBuffer:instBuf offset:(NSUInteger) instOff atIndex:0];
        [enc setFragmentBuffer:instBuf offset:(NSUInteger) instOff atIndex:0];
        if (uBuf != nil) {
            [enc setVertexBuffer:uBuf offset:(NSUInteger) uOff atIndex:1];
            [enc setFragmentBuffer:uBuf offset:(NSUInteger) uOff atIndex:1];
        }
        if (!mtlBindDrawSource(ctx, pool, enc, cmd)) {
            [enc endEncoding];
            return false;
        }
        [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip
                vertexStart:0u
                vertexCount:4u
              instanceCount:(NSUInteger) cmd.drawCount];
    }
    [enc endEncoding];
    *outEndIdx = runEnd;
    return true;
}

static fn mtlReleasePresentBuffers(MtlGraphicsContext *ctx)
{
    if (ctx == nullptr)
        return;

    for (u32 i = 0u; i < MTL_SURFACE_BUFFER_COUNT; i++) {
        id<MTLTexture> sv = MtlGfx_presentSrgbAt(ctx, i);
        if (sv != nil) {
            [sv release];
            MtlGfx_setPresentSrgbAt(ctx, i, nil);
        }
        id<MTLTexture> t = MtlGfx_presentTexAt(ctx, i);
        if (t != nil) {
            [t release];
            MtlGfx_setPresentTexAt(ctx, i, nil);
        }
        IOSurfaceRef s = MtlGfx_presentSurfaceAt(ctx, i);
        if (s != nullptr) {
            CFRelease(s);
            MtlGfx_setPresentSurfaceAt(ctx, i, nullptr);
        }
    }
    MtlGfx_setPresentSize(ctx, 0u, 0u);
    MtlGfx_setPresentIndex(ctx, 0u);
    MtlGfx_setPresentIsHdr(ctx, false);
}

static bool mtlEnsurePresentBuffers(MtlGraphicsContext *ctx, u32 width, u32 height)
{
    if (ctx == nullptr || width == 0u || height == 0u)
        return false;

    bool wantHdr = MtlGfx_surfaceHdr(ctx);
    if (MtlGfx_presentW(ctx) >= width && MtlGfx_presentH(ctx) >= height &&
        MtlGfx_presentIsHdr(ctx) == wantHdr) {
        bool allReady = true;
        for (u32 i = 0u; i < MTL_SURFACE_BUFFER_COUNT; i++) {
            if (MtlGfx_presentSurfaceAt(ctx, i) == nullptr ||
                MtlGfx_presentTexAt(ctx, i) == nil ||
                MtlGfx_presentSrgbAt(ctx, i) == nil) {
                allReady = false;
            }
        }
        if (allReady)
            return true;
    }

    u32 allocW = width > MtlGfx_presentW(ctx) ? width : MtlGfx_presentW(ctx);
    u32 allocH = height > MtlGfx_presentH(ctx) ? height : MtlGfx_presentH(ctx);
    mtlReleasePresentBuffers(ctx);

    u32 bpe = wantHdr ? 8u : 4u;
    u32 rowBytes = ((allocW * bpe) + 63u) & ~63u;
    u32 pixelFmt = wantHdr ? 0x52476841u : 0x42475241u;
    NSDictionary *props = @{
        (id) kIOSurfaceWidth: @(allocW),
        (id) kIOSurfaceHeight: @(allocH),
        (id) kIOSurfaceBytesPerElement: @(bpe),
        (id) kIOSurfaceBytesPerRow: @(rowBytes),
        (id) kIOSurfacePixelFormat: @(pixelFmt),
    };
    MTLTextureDescriptor *desc = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:(wantHdr ? MTLPixelFormatRGBA16Float : MTLPixelFormatBGRA8Unorm)
                                     width:(NSUInteger) allocW
                                    height:(NSUInteger) allocH
                                 mipmapped:NO];
    desc.storageMode = MTLStorageModeShared;
    desc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderWrite;

    id<MTLDevice> dev = MtlGfx_device(ctx);
    CFStringRef csName = wantHdr ? kCGColorSpaceExtendedLinearDisplayP3 : kCGColorSpaceSRGB;
    for (u32 i = 0u; i < MTL_SURFACE_BUFFER_COUNT; i++) {
        IOSurfaceRef surf = IOSurfaceCreate((CFDictionaryRef) props);
        if (surf == nullptr) {
            mtlReleasePresentBuffers(ctx);
            return false;
        }
        IOSurfaceSetValue(surf, kIOSurfaceColorSpace, csName);
        id<MTLTexture> tex = [dev newTextureWithDescriptor:desc iosurface:surf plane:0u];
        if (tex == nil) {
            CFRelease(surf);
            mtlReleasePresentBuffers(ctx);
            return false;
        }
        id<MTLTexture> view = wantHdr
            ? [tex retain]
            : [tex newTextureViewWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB];
        if (view == nil) {
            [tex release];
            CFRelease(surf);
            mtlReleasePresentBuffers(ctx);
            return false;
        }
        MtlGfx_setPresentSurfaceAt(ctx, i, surf);
        MtlGfx_setPresentTexAt(ctx, i, tex);
        MtlGfx_setPresentSrgbAt(ctx, i, view);
    }
    MtlGfx_setPresentSize(ctx, allocW, allocH);
    MtlGfx_setPresentIndex(ctx, 0u);
    MtlGfx_setPresentIsHdr(ctx, wantHdr);
    return true;
}

/**
 * Compute the seam layer frame in logical points: pinned at the top-left of a
 * flipped host, bottom-aligned otherwise. Reads the superlayer, so Thread 0 only.
 * @param layer seam CALayer
 * @param bufW  screen-sized buffer width in pixels
 * @param bufH  screen-sized buffer height in pixels
 * @param scale layer contentsScale (backing scale factor)
 * @return frame in logical points
 */
static bool mtlIsBackingSurfaceLayer(CALayer *layer)
{
    if (layer == nil)
        return false;

    return [[layer name] isEqualToString:@"graphvex.iosurface.backing"];
}

static CGRect mtlLayerTargetFrame(CALayer *layer, u32 bufW, u32 bufH, u32 viewportH, CGFloat scale)
{
    CGFloat layerW = (CGFloat) bufW / scale;
    CGFloat layerH = (CGFloat) bufH / scale;
    CALayer *superLayer = [layer superlayer];
    bool flipped = (superLayer != nil) ? [superLayer contentsAreFlipped] : true;
    CGFloat originY = 0.0;
    if (!flipped)
        originY = ((CGFloat) viewportH / scale) - layerH;

    return CGRectMake(0.0, originY, layerW, layerH);
}

;;INTENTION("Hosts the triple-buffered monitor-sized IOSurface on a dedicated child CALayer pinned at (0,0) inside the caller's draw host view so AppKit never overwrites contentsGravity and resizing never recomputes sublayer origin, or directly on DumbWindowSurfaceView's backing CALayer. Off Thread 0 only a CALayer is accepted and no AppKit or superlayer state is read.")
static CALayer *mtlResolvePresentLayer(const MtlGraphicsContext *ctx,
                                       any nativeSurface,
                                       u32 bufW, u32 bufH, u32 viewportH,
                                       bool forceSync, bool *outFlush,
                                       CGRect *outFrame, CGFloat *outScale,
                                       bool *outUpdateGeom)
{
    if (outFlush != nullptr)
        *outFlush = false;

    if (outUpdateGeom != nullptr)
        *outUpdateGeom = false;

    id obj = (id) nativeSurface;
    if (obj == nil)
        return nil;

    bool onMain = [NSThread isMainThread];
    BOOL opaqueFlag = MtlGfx_surfaceOpaque(ctx) ? YES : NO;
    CALayer *layer = nil;
    bool liveResize = false;
    CGFloat backingScale = 1.0;
    if ([obj isKindOfClass:[NSView class]]) {
        if (!onMain)
            return nil;

        NSView *targetView = (NSView*) obj;
        [targetView setWantsLayer:YES];
        CALayer *host = [targetView layer];
        if (host == nil)
            return nil;

        if ([host isOpaque] != opaqueFlag)
            [host setOpaque:opaqueFlag];

        if (![host masksToBounds])
            [host setMasksToBounds:YES];

        for (CALayer *sub in [host sublayers]) {
            if ([[sub name] isEqualToString:@"graphvex.iosurface.surface"]) {
                layer = sub;
                break;
            }
        }
        if (layer == nil) {
            layer = [CALayer layer];
            [layer setName:@"graphvex.iosurface.surface"];
            [layer setOpaque:opaqueFlag];
            [layer setAutoresizingMask:0];
            [layer setContentsGravity:kCAGravityTopLeft];
            [host addSublayer:layer];
        }
        NSWindow *win = [targetView window];
        liveResize = [targetView inLiveResize] || (win != nil && [win inLiveResize]);
        f32 ctxScale = MtlGfx_surfaceScale(ctx);
        if (ctxScale > 0.0f) {
            backingScale = (CGFloat) ctxScale;
        } else {
            NSRect vBounds = [targetView bounds];
            if (vBounds.size.width > 0.0) {
                NSRect vBacking = [targetView convertRectToBacking:vBounds];
                if (vBacking.size.width > 0.0)
                    backingScale = vBacking.size.width / vBounds.size.width;
            }
        }

        CGFloat layerW = (CGFloat) bufW / backingScale;
        CGFloat layerH = (CGFloat) bufH / backingScale;
        bool flipped = [host contentsAreFlipped];
        CGFloat originY = flipped ? 0.0 : ([host bounds].size.height - layerH);
        if (outFrame != nullptr)
            *outFrame = CGRectMake(0.0, originY, layerW, layerH);

        if (outScale != nullptr)
            *outScale = backingScale;

        if (outUpdateGeom != nullptr)
            *outUpdateGeom = true;
    } else if ([obj isKindOfClass:[CALayer class]]) {
        layer = (CALayer*) obj;
        f32 sc = MtlGfx_surfaceScale(ctx);
        backingScale = (sc > 0.0f) ? (CGFloat) sc : 1.0;
        liveResize = MtlGfx_surfaceLiveResize(ctx);
        if (onMain && outFrame != nullptr && !mtlIsBackingSurfaceLayer(layer))
            *outFrame = mtlLayerTargetFrame(layer, bufW, bufH, viewportH, backingScale);

        if (outScale != nullptr)
            *outScale = backingScale;

        if (outUpdateGeom != nullptr)
            *outUpdateGeom = true;
    } else {
        return nil;
    }
    if (outFlush != nullptr)
        *outFlush = onMain && forceSync && !liveResize;

    return layer;
}

/**
 * Pick the buffer to render into. Prefers an unused surface not currently
 * bound to the layer (clean alternation), then falls back to any unused
 * surface (mailbox overwrite of the free backbuffer). Thread 0 may overwrite
 * as a last resort; the background thread backs off if both are in use.
 * @param ctx                 Metal context
 * @param allowOverwriteInUse true on Thread 0
 * @param currentOnLayer      surface currently bound to layer.contents (or nullptr)
 * @return buffer index, or MTL_SURFACE_BUFFER_COUNT when none is free
 */
static u32 mtlPickPresentSlot(const MtlGraphicsContext *ctx, bool allowOverwriteInUse,
                              IOSurfaceRef currentOnLayer)
{
    u32 base = MtlGfx_presentIndex(ctx) % MTL_SURFACE_BUFFER_COUNT;
    for (u32 i = 0u; i < MTL_SURFACE_BUFFER_COUNT; i++) {
        u32 idx = (base + i) % MTL_SURFACE_BUFFER_COUNT;
        IOSurfaceRef s = MtlGfx_presentSurfaceAt(ctx, idx);
        if (s != nullptr && !IOSurfaceIsInUse(s) && s != currentOnLayer)
            return idx;
    }
    for (u32 i = 0u; i < MTL_SURFACE_BUFFER_COUNT; i++) {
        u32 idx = (base + i) % MTL_SURFACE_BUFFER_COUNT;
        IOSurfaceRef s = MtlGfx_presentSurfaceAt(ctx, idx);
        if (s != nullptr && !IOSurfaceIsInUse(s))
            return idx;
    }
    if (allowOverwriteInUse) {
        if (currentOnLayer != nullptr) {
            for (u32 i = 0u; i < MTL_SURFACE_BUFFER_COUNT; i++) {
                u32 idx = (base + i) % MTL_SURFACE_BUFFER_COUNT;
                IOSurfaceRef s = MtlGfx_presentSurfaceAt(ctx, idx);
                if (s != nullptr && s != currentOnLayer)
                    return idx;
            }
        }
        return base;
    }

    return MTL_SURFACE_BUFFER_COUNT;
}

;;INTENTION("Applies Extended Dynamic Range opt-in on CALayer via runtime selectors so it works across macOS 10.15 through macOS 26+ without SDK-version compile errors.")
static fn mtlApplyLayerHDR(CALayer *layer, bool hdrEnabled, f32 headroom)
{
    if (layer == nil)
        return;

    SEL edrSel = NSSelectorFromString(@"setWantsExtendedDynamicRangeContent:");
    if ([layer respondsToSelector:edrSel]) {
        fn (*sendBool)(id, SEL, BOOL) = (fn (*) (id, SEL, BOOL)) objc_msgSend;
        sendBool(layer, edrSel, hdrEnabled ? YES : NO);
    }

    SEL headroomSel = NSSelectorFromString(@"setContentsHeadroom:");
    if ([layer respondsToSelector:headroomSel]) {
        CGFloat hr = (hdrEnabled && headroom > 1.0f) ? (CGFloat) headroom : 1.0;
        fn (*sendFloat)(id, SEL, CGFloat) = (fn (*) (id, SEL, CGFloat)) objc_msgSend;
        sendFloat(layer, headroomSel, hr);
    }
}

;;INTENTION("Thread 0 only. Atomically updates layer.frame, contentsRect, contentsScale, EDR flags, and contents inside one CATransaction on oversized screen-sized IOSurfaces with masksToBounds=NO so WindowServer never sees a split frame/crop mismatch and stays on its direct-scanout path. Flushes CATransaction solely when a synchronous present is requested outside live resize; during every resize step the commit rides AppKit's open resize transaction with no flush. Kicks layer.contents via nil when re-presenting the same IOSurfaceRef pointer so Core Animation never drops mailbox updates.")
static fn mtlCommitPresentLayer(CALayer *layer, IOSurfaceRef surf,
                                bool updateGeom, CGRect targetFrame,
                                CGFloat targetScale, u32 viewportW, u32 viewportH,
                                u32 bufW, u32 bufH, BOOL opaqueFlag,
                                bool hdrEnabled, f32 hdrHeadroom, bool flushNow)
{
    if (layer == nil || surf == nullptr)
        return;

    bool isBacking = mtlIsBackingSurfaceLayer(layer);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if ([layer isOpaque] != opaqueFlag)
        [layer setOpaque:opaqueFlag];

    mtlApplyLayerHDR(layer, hdrEnabled, hdrHeadroom);

    if (isBacking) {
        if ([layer masksToBounds])
            [layer setMasksToBounds:NO];

        if ([layer backgroundColor] != nil)
            [layer setBackgroundColor:nil];

        CGFloat safeScale = targetScale > 0.0 ? targetScale : 1.0;
        if ([layer contentsScale] != safeScale)
            [layer setContentsScale:safeScale];

        if (viewportW > 0u && viewportH > 0u) {
            CGRect exactFrame = CGRectMake(0.0, 0.0,
                                           (CGFloat) viewportW / safeScale,
                                           (CGFloat) viewportH / safeScale);
            if (!CGRectEqualToRect([layer frame], exactFrame))
                [layer setFrame:exactFrame];
        }

        CGFloat uW = (bufW > 0u && viewportW > 0u && viewportW < bufW)
            ? (CGFloat) viewportW / (CGFloat) bufW
            : 1.0;
        CGFloat uH = (bufH > 0u && viewportH > 0u && viewportH < bufH)
            ? (CGFloat) viewportH / (CGFloat) bufH
            : 1.0;
        CGRect crop = [layer contentsAreFlipped]
            ? CGRectMake(0.0, 0.0, uW, uH)
            : CGRectMake(0.0, 1.0 - uH, uW, uH);
        if (!CGRectEqualToRect([layer contentsRect], crop))
            [layer setContentsRect:crop];

        if (![[layer contentsGravity] isEqualToString:kCAGravityResize])
            [layer setContentsGravity:kCAGravityResize];
    } else if (updateGeom) {
        if ([layer isHidden])
            [layer setHidden:NO];

        if (!CGRectEqualToRect([layer frame], targetFrame))
            [layer setFrame:targetFrame];

        if ([layer contentsScale] != targetScale)
            [layer setContentsScale:targetScale];

        [layer setContentsGravity:kCAGravityTopLeft];
    }
    if ([layer contents] == (id) surf)
        [layer setContents:nil];

    [layer setContents:(id) surf];
    [CATransaction commit];
    if (flushNow)
        [CATransaction flush];
}

;;INTENTION("Thread 0 commits inline and bumps the epoch so any earlier queued background publish drops itself. The background thread never touches AppKit, the superlayer, or CATransaction flush: it hands the finished buffer to the main queue, which applies it only if the gate is alive and the epoch still matches the snapshot taken before the GPU work began.")
static fn mtlPublishPresent(MtlGraphicsContext *ctx, CALayer *layer, IOSurfaceRef surf,
                            bool updateGeom, CGRect targetFrame, CGFloat targetScale,
                            u32 viewportW, u32 viewportH, bool flushNow, u64 startEpoch)
{
    MtlPresentGate *gate = MtlGfx_presentGate(ctx);
    BOOL opaqueFlag = MtlGfx_surfaceOpaque(ctx) ? YES : NO;
    bool hdrEnabled = MtlGfx_presentIsHdr(ctx);
    f32 hdrHeadroom = MtlGfx_surfaceHdrHeadroom(ctx);
    u32 bufW = MtlGfx_presentW(ctx);
    u32 bufH = MtlGfx_presentH(ctx);
    if ([NSThread isMainThread]) {
        if (gate != nil)
            (discard) [gate bumpEpoch];

        mtlCommitPresentLayer(layer, surf, updateGeom, targetFrame, targetScale,
                              viewportW, viewportH, bufW, bufH, opaqueFlag,
                              hdrEnabled, hdrHeadroom, flushNow);
        return;
    }
    if (gate == nil || layer == nil || surf == nullptr)
        return;

    [gate retain];
    [layer retain];
    CFRetain(surf);
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([gate isAlive] && [gate epoch] == startEpoch) {
            CGRect frame = mtlIsBackingSurfaceLayer(layer)
                ? CGRectZero
                : mtlLayerTargetFrame(layer, bufW, bufH, viewportH, targetScale);
            mtlCommitPresentLayer(layer, surf, true, frame, targetScale,
                                  viewportW, viewportH, bufW, bufH, opaqueFlag,
                                  hdrEnabled, hdrHeadroom, false);
        }
        CFRelease(surf);
        [layer release];
        [gate release];
    });
}

static fn mtlSetSurfacePurgeable(any context, bool purgeable);

static bool mtlSubmitToSurface(any context, ImagePool pool,
                               any nativeSurface,
                               u32 viewportW, u32 viewportH,
                               u32 surfaceW, u32 surfaceH,
                               const GraphicsCommand *cmds, u32 count)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (ctx == nullptr || (pool.pointer == nullptr || pool.pointer == FREED) || nativeSurface == nullptr)
        return false;

    if (!MtlGuard_check("mtlSubmitToSurface", MtlGfx_device(ctx), MtlGfx_queue(ctx), MtlGfx_deviceLostPtr(ctx)))
        return false;

    u32 drawW = surfaceW >= viewportW ? surfaceW : viewportW;
    u32 drawH = surfaceH >= viewportH ? surfaceH : viewportH;

    mtlDrainPendingPresent(ctx);

    @autoreleasepool {
        if (!mtlEnsurePresentBuffers(ctx, drawW, drawH))
            return false;

        if (MtlGfx_surfacePurgeable(ctx))
            mtlSetSurfacePurgeable(ctx, false);

        bool flushNow = false;
        CGRect targetFrame = CGRectZero;
        CGFloat targetScale = 1.0;
        bool updateGeom = false;
        CALayer *layer = mtlResolvePresentLayer(
            ctx, nativeSurface, MtlGfx_presentW(ctx), MtlGfx_presentH(ctx),
            viewportH, MtlGfx_syncPresent(ctx), &flushNow,
            &targetFrame, &targetScale, &updateGeom);
        if (layer == nil)
            return false;

        MtlPresentGate *gate = MtlGfx_presentGate(ctx);
        u64 startEpoch = gate != nil ? [gate epoch] : 0u;
        bool onMain = [NSThread isMainThread];
        IOSurfaceRef currentOnLayer = onMain ? (IOSurfaceRef) [layer contents] : nullptr;
        u32 slot = mtlPickPresentSlot(ctx, onMain, currentOnLayer);
        if (slot >= MTL_SURFACE_BUFFER_COUNT)
            return false;
        IOSurfaceRef surf = MtlGfx_presentSurfaceAt(ctx, slot);
        id<MTLTexture> rawTex = MtlGfx_presentTexAt(ctx, slot);
        id<MTLTexture> srgbView = MtlGfx_presentSrgbAt(ctx, slot);
        if (surf == nullptr || rawTex == nil || srgbView == nil)
            return false;

        id<MTLCommandBuffer> cmdBuf = [MtlGfx_queue(ctx) commandBuffer];
        if (cmdBuf == nil)
            return false;

        bool hasClear = false;
        u32 clearRGBA = 0u;
        bool ok = true;
        for (u32 i = 0u; i < count && ok; i++) {
            GraphicsCommand c = cmds[i];
            switch (c.kind) {
                case GRAPHICS_CMD_CLEAR:
                    hasClear = true;
                    clearRGBA = c.clearColorRGBA;
                    break;
                case GRAPHICS_CMD_DRAW: {
                    u32 runEnd = i + 1u;
                    ok = mtlEncodeSurfaceDrawRun(
                        ctx, pool, cmdBuf, srgbView, viewportW, viewportH,
                        hasClear, clearRGBA, cmds, count, i, &runEnd);
                    hasClear = false;
                    i = runEnd - 1u;
                    break;
                }
                case GRAPHICS_CMD_COPY:
                    if (hasClear) {
                        ok = mtlFlushSurfaceClear(cmdBuf, srgbView, clearRGBA, viewportW, viewportH);
                        hasClear = false;
                    }
                    if (ok)
                        ok = mtlEncodeSurfaceCopy(ctx, pool, cmdBuf, rawTex, viewportW, viewportH, c);
                    break;
                case GRAPHICS_CMD_DISPATCH:
                    if (hasClear) {
                        ok = mtlFlushSurfaceClear(cmdBuf, srgbView, clearRGBA, viewportW, viewportH);
                        hasClear = false;
                    }
                    if (ok)
                        ok = mtlEncodeDispatch(ctx, pool, cmdBuf, c);
                    break;
                case GRAPHICS_CMD_PRESENT:
                    break;
                default:
                    ok = false;
                    break;
            }
        }
        if (ok && hasClear)
            ok = mtlFlushSurfaceClear(cmdBuf, srgbView, clearRGBA, viewportW, viewportH);

        if (!ok)
            return false;

        if (!mtlWaitBounded(ctx, cmdBuf))
            return false;

        mtlPublishPresent(ctx, layer, surf, updateGeom, targetFrame, targetScale,
                          viewportW, viewportH, flushNow, startEpoch);
        MtlGfx_setPresentIndex(ctx, (slot + 1u) % MTL_SURFACE_BUFFER_COUNT);
        return true;
    }
}

static bool mtlEncodePresentSource(MtlGraphicsContext *ctx, ImagePool pool,
                                   id<MTLCommandBuffer> cmdBuf, id<MTLTexture> dstTex,
                                   u32 dstW, u32 dstH, const Image *image)
{
    MtlPresentUniform u;
    memset(&u, 0, sizeof(MtlPresentUniform));
    u.srcWidth = Image_width(image);
    u.srcHeight = Image_height(image);
    u.srcStrideBytes = Image_strideBytes(image);
    u.dstWidth = dstW;
    u.dstHeight = dstH;
    u.linearize = MtlGfx_presentIsHdr(ctx) ? 1u : 0u;

    if (Image_isBacking(image)) {
        const GraphicsBackingImage *bi = Image_asBackingConst(image);
        id<MTLTexture> p0 = nil;
        id<MTLTexture> p1 = nil;
        PixelFormat bFmt = PIXEL_FORMAT_RGBA8_UNORM;
        if (!mtlResolveBacking(ctx, GraphicsBackingImage_backingSlot(bi), &p0, &p1, &bFmt))
            return false;

        id<MTLComputeCommandEncoder> enc = [cmdBuf computeCommandEncoder];
        if (enc == nil)
            return false;

        if (bFmt == PIXEL_FORMAT_NV12 && p1 != nil) {
            id<MTLComputePipelineState> pipe = MtlGfx_presentBackingNv12Pipe(ctx);
            [enc setComputePipelineState:pipe];
            [enc setTexture:p0 atIndex:0];
            [enc setTexture:p1 atIndex:1];
            [enc setTexture:dstTex atIndex:2];
            [enc setBytes:&u length:sizeof u atIndex:0];
            mtlDispatch2D(enc, pipe, u.dstWidth, u.dstHeight);
        } else {
            id<MTLComputePipelineState> pipe = MtlGfx_presentBackingRgbaPipe(ctx);
            [enc setComputePipelineState:pipe];
            [enc setTexture:p0 atIndex:0];
            [enc setTexture:dstTex atIndex:1];
            [enc setBytes:&u length:sizeof u atIndex:0];
            mtlDispatch2D(enc, pipe, u.dstWidth, u.dstHeight);
        }
        [enc endEncoding];
        return true;
    }

    const GraphicsImage *gi = Image_asGraphicsConst(image);
    id<MTLBuffer> srcBuf = nil;
    bytes srcOff = 0u;
    if (!mtlResolveBuffer(ctx, pool, GraphicsImage_data(gi), Image_byteSize(image), &srcBuf, &srcOff))
        return false;

    id<MTLComputeCommandEncoder> enc = [cmdBuf computeCommandEncoder];
    if (enc == nil)
        return false;

    id<MTLComputePipelineState> pipe = MtlGfx_presentPipe(ctx);
    [enc setComputePipelineState:pipe];
    [enc setBuffer:srcBuf offset:(NSUInteger) srcOff atIndex:0];
    [enc setTexture:dstTex atIndex:0];
    [enc setBytes:&u length:sizeof u atIndex:1];
    mtlDispatch2D(enc, pipe, u.dstWidth, u.dstHeight);
    [enc endEncoding];
    return true;
}

;;INTENTION("Unified triple-buffered 3-IOSurface present path shared by both mtlSubmitToSurface and mtlPresentImage with zero CAMetalLayer swapchain")
static bool mtlPresentImage(any context, ImagePool pool,
                            any nativeSurface, const Image *image)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (ctx == nullptr || (pool.pointer == nullptr || pool.pointer == FREED) || !Image_isValid(image))
        return false;

    if (!MtlGuard_check("mtlPresentImage", MtlGfx_device(ctx), MtlGfx_queue(ctx), MtlGfx_deviceLostPtr(ctx)))
        return false;

    if (nativeSurface == nullptr)
        return true;

    @autoreleasepool {
        u32 imgW = Image_width(image);
        u32 imgH = Image_height(image);

        mtlDrainPendingPresent(ctx);
        if (!mtlEnsurePresentBuffers(ctx, imgW, imgH))
            return false;

        if (MtlGfx_surfacePurgeable(ctx))
            mtlSetSurfacePurgeable(ctx, false);

        bool flushNow = false;
        CGRect targetFrame = CGRectZero;
        CGFloat targetScale = 1.0;
        bool updateGeom = false;
        CALayer *layer = mtlResolvePresentLayer(
            ctx, nativeSurface, MtlGfx_presentW(ctx), MtlGfx_presentH(ctx),
            imgH, MtlGfx_syncPresent(ctx), &flushNow,
            &targetFrame, &targetScale, &updateGeom);
        if (layer == nil)
            return false;

        MtlPresentGate *gate = MtlGfx_presentGate(ctx);
        u64 startEpoch = gate != nil ? [gate epoch] : 0u;
        bool onMain = [NSThread isMainThread];
        IOSurfaceRef currentOnLayer = onMain ? (IOSurfaceRef) [layer contents] : nullptr;
        u32 slot = mtlPickPresentSlot(ctx, onMain, currentOnLayer);
        if (slot >= MTL_SURFACE_BUFFER_COUNT)
            return false;
        IOSurfaceRef surf = MtlGfx_presentSurfaceAt(ctx, slot);
        id<MTLTexture> rawTex = MtlGfx_presentTexAt(ctx, slot);
        if (surf == nullptr || rawTex == nil)
            return false;

        id<MTLCommandBuffer> cmdBuf = [MtlGfx_queue(ctx) commandBuffer];
        if (cmdBuf == nil)
            return false;

        if (!mtlEncodePresentSource(ctx, pool, cmdBuf, rawTex, imgW, imgH, image))
            return false;

        if (!mtlWaitBounded(ctx, cmdBuf))
            return false;

        mtlPublishPresent(ctx, layer, surf, updateGeom, targetFrame, targetScale,
                          imgW, imgH, flushNow, startEpoch);
        MtlGfx_setPresentIndex(ctx, (slot + 1u) % MTL_SURFACE_BUFFER_COUNT);
        return true;
    }
}

static fn mtlSetSyncPresent(any context, bool sync)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (ctx != nullptr)
        MtlGfx_setSyncPresent(ctx, sync);
}

static fn mtlSetSurfacePurgeable(any context, bool purgeable)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (!ctx)
        return;

    mtlDrainPendingPresent(ctx);
    u32 state = purgeable ? kIOSurfacePurgeableVolatile : kIOSurfacePurgeableNonVolatile;
    for (u32 i = 0u; i < MTL_SURFACE_BUFFER_COUNT; i++) {
        IOSurfaceRef surf = MtlGfx_presentSurfaceAt(ctx, i);
        if (surf != nullptr)
            (discard) IOSurfaceSetPurgeable(surf, state, nullptr);
    }
    MtlGfx_setSurfacePurgeable(ctx, purgeable);
}

static fn mtlSetSurfaceOpaque(any context, bool opaque)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (ctx != nullptr)
        MtlGfx_setSurfaceOpaque(ctx, opaque);
}

static fn mtlSetSurfaceScale(any context, f32 scale)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (ctx != nullptr)
        MtlGfx_setSurfaceScale(ctx, scale);
}

static fn mtlSetSurfaceLiveResize(any context, bool liveResize)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (ctx == nullptr)
        return;

    MtlGfx_setSurfaceLiveResize(ctx, liveResize);
    MtlPresentGate *gate = MtlGfx_presentGate(ctx);
    if (liveResize && gate != nil)
        (discard) [gate bumpEpoch];
}

static fn mtlSetSurfaceHDR(any context, bool enabled, f32 headroom)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (ctx == nullptr)
        return;

    MtlGfx_setSurfaceHdr(ctx, enabled);
    MtlGfx_setSurfaceHdrHeadroom(ctx, headroom);
}

;;DECONSTRUCT
static fn mtlDestroyGraphicsContext(any context)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (ctx == nullptr)
        return;

    SecureHandle sh = MtlGfx_selfHandle(ctx);
    MtlPresentGate *gate = MtlGfx_presentGate(ctx);
    if (gate != nil) {
        [gate invalidate];
        [gate release];
        MtlGfx_setPresentGate(ctx, nil);
    }
    mtlDrainPendingPresent(ctx);
    for (u32 i = 0u; i < MTL_MAX_BACKING_IMAGES; i++)
        mtlReleaseBacking(context, i + 1u);

    u32 nCustom = MtlGfx_customCount(ctx);
    for (u32 i = 0u; i < nCustom; i++) {
        id<MTLComputePipelineState> p = MtlGfx_customPipeAt(ctx, i);
        if (p != nil)
            [p release];

        id<MTLRenderPipelineState> rp = MtlGfx_renderPipeAt(ctx, i);
        if (rp != nil)
            [rp release];

        id<MTLRenderPipelineState> srp = MtlGfx_surfaceRenderPipeAt(ctx, i);
        if (srp != nil)
            [srp release];

        id<MTLRenderPipelineState> hsrp = MtlGfx_hdrSurfaceRenderPipeAt(ctx, i);
        if (hsrp != nil)
            [hsrp release];

        id<MTLRenderPipelineState> mrp = MtlGfx_meshRenderPipeAt(ctx, i);
        if (mrp != nil)
            [mrp release];
    }
    mtlReleasePresentBuffers(ctx);
    if (MtlGfx_depthTex(ctx) != nil)
        [MtlGfx_depthTex(ctx) release];

    if (MtlGfx_depthStateRW(ctx) != nil)
        [MtlGfx_depthStateRW(ctx) release];

    if (MtlGfx_depthStateRO(ctx) != nil)
        [MtlGfx_depthStateRO(ctx) release];

    if (MtlGfx_renderTex(ctx) != nil)
        [MtlGfx_renderTex(ctx) release];

    if (MtlGfx_dummyTex(ctx) != nil)
        [MtlGfx_dummyTex(ctx) release];

    if (MtlGfx_dummyBuf(ctx) != nil)
        [MtlGfx_dummyBuf(ctx) release];

    if (MtlGfx_copyBackingNv12Pipe(ctx) != nil)
        [MtlGfx_copyBackingNv12Pipe(ctx) release];

    if (MtlGfx_copyBackingRgbaPipe(ctx) != nil)
        [MtlGfx_copyBackingRgbaPipe(ctx) release];

    if (MtlGfx_presentBackingNv12Pipe(ctx) != nil)
        [MtlGfx_presentBackingNv12Pipe(ctx) release];

    if (MtlGfx_presentBackingRgbaPipe(ctx) != nil)
        [MtlGfx_presentBackingRgbaPipe(ctx) release];

    if (MtlGfx_presentPipe(ctx) != nil)
        [MtlGfx_presentPipe(ctx) release];

    if (MtlGfx_copyToTexPipe(ctx) != nil)
        [MtlGfx_copyToTexPipe(ctx) release];

    if (MtlGfx_copyPipe(ctx) != nil)
        [MtlGfx_copyPipe(ctx) release];

    if (MtlGfx_clearPipe(ctx) != nil)
        [MtlGfx_clearPipe(ctx) release];

    if (MtlGfx_library(ctx) != nil)
        [MtlGfx_library(ctx) release];

    u32 nCached = MtlGfx_cachedLibCount(ctx);
    for (u32 i = 0u; i < nCached; i++) {
        id<MTLLibrary> clib = MtlGfx_cachedLibAt(ctx, i);
        if (clib != nil)
            [clib release];
    }
    if (MtlGfx_ownsDevice(ctx)) {
        if (MtlGfx_queue(ctx) != nil)
            [MtlGfx_queue(ctx) release];

        if (MtlGfx_device(ctx) != nil)
            [MtlGfx_device(ctx) release];
    }
    pthread_mutex_destroy(MtlGfx_backingLock(ctx));
    if (SecureHandle_isValid(sh))
        (discard) SecureMemoryArena_free(Graphvex_secureArena(), sh);
}

static id<MTLComputePipelineState> mtlBuildPipeline(id<MTLDevice> dev,
                                                    id<MTLLibrary> lib,
                                                    string fnName)
{
    NSString *name = [NSString stringWithUTF8String:fnName];
    id<MTLFunction> func = [lib newFunctionWithName:name];
    if (func == nil) {
        fprint(stderr, "mtlBuildPipeline: missing function ", fnName);
        return nil;
    }
    NSError *err = nil;
    id<MTLComputePipelineState> pipe = [dev newComputePipelineStateWithFunction:func error:&err];
    [func release];
    if (pipe == nil) {
        string desc = err != nil ? (string) [[err localizedDescription] UTF8String] : "unknown error";
        fprint(stderr, "mtlBuildPipeline: pipeline failed for ", fnName, ": ", desc);
    }
    return pipe;
}

static id<MTLRenderPipelineState> mtlBuildRenderPipeline(id<MTLDevice> dev,
                                                         id<MTLLibrary> lib,
                                                         string entryPair,
                                                         MTLPixelFormat pixelFormat,
                                                         bool withDepth)
{
    string colon = nullptr;
    for (string p = entryPair; *p != '\0'; p++) {
        if (*p == ':') {
            colon = p;
            break;
        }
    }
    if (colon == nullptr || colon == entryPair || colon[1] == '\0')
        return nil;

    NSString *vertName = [[NSString alloc] initWithBytes:entryPair
                                                  length:(NSUInteger) (colon - entryPair)
                                                encoding:NSUTF8StringEncoding];
    NSString *fragName = [NSString stringWithUTF8String:(colon + 1)];
    id<MTLFunction> vertFn = [lib newFunctionWithName:vertName];
    id<MTLFunction> fragFn = [lib newFunctionWithName:fragName];
    [vertName release];
    if (vertFn == nil || fragFn == nil) {
        fprint(stderr, "mtlBuildRenderPipeline: missing function in ", entryPair);
        if (vertFn != nil)
            [vertFn release];

        if (fragFn != nil)
            [fragFn release];

        return nil;
    }

    MTLRenderPipelineDescriptor *desc = [[MTLRenderPipelineDescriptor alloc] init];
    desc.vertexFunction = vertFn;
    desc.fragmentFunction = fragFn;
    desc.colorAttachments[0].pixelFormat = pixelFormat;
    desc.colorAttachments[0].blendingEnabled = YES;
    desc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
    desc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
    desc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
    desc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    desc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
    desc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    if (withDepth)
        desc.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;

    NSError *err = nil;
    id<MTLRenderPipelineState> pipe = [dev newRenderPipelineStateWithDescriptor:desc error:&err];
    [desc release];
    [vertFn release];
    [fragFn release];
    if (pipe == nil) {
        string descStr = err != nil ? (string) [[err localizedDescription] UTF8String] : "unknown error";
        fprint(stderr, "mtlBuildRenderPipeline: pipeline failed for ", entryPair, ": ", descStr);
    }
    return pipe;
}

static bool mtlPathEquals(string a, string b)
{
    if (!a || !b)
        return false;

    u32 i = 0u;
    while (a[i] != '\0' && b[i] != '\0') {
        if (a[i] != b[i])
            return false;
        i++;
    }
    return a[i] == b[i];
}

static bool mtlIsMetallibMagic(const u8 *data, bytes len)
{
    if (!data || len < 4u)
        return false;

    return data[0] == (u8) 'M' &&
           data[1] == (u8) 'T' &&
           data[2] == (u8) 'L' &&
           data[3] == (u8) 'B';
}

static bool mtlBuildMetallibPath(utf8 *dst, bytes cap, string prefix,
                                 string stem, bytes stemLen)
{
    if (!dst || cap == 0u || !stem || stemLen == 0u)
        return false;

    bytes pLen = 0u;
    if (prefix) {
        while (prefix[pLen] != '\0')
            pLen++;
    }
    string ext = ".metallib";
    bytes extLen = 9u;
    if (pLen + stemLen + extLen + 1u > cap)
        return false;

    if (pLen > 0u)
        memcpy(dst, prefix, pLen);

    memcpy(dst + pLen, stem, stemLen);
    memcpy(dst + pLen + stemLen, ext, extLen);
    dst[pLen + stemLen + extLen] = '\0';
    return true;
}

static ShaderBytes mtlLoadShaderOrMetallib(string path)
{
    if (!path) {
        ShaderBytes empty;
        memset(&empty, 0, sizeof(ShaderBytes));
        return empty;
    }

    bytes len = 0u;
    while (path[len] != '\0')
        len++;

    bool isMetalSrc = len > 6u &&
                      path[len - 6u] == '.' &&
                      path[len - 5u] == 'm' &&
                      path[len - 4u] == 'e' &&
                      path[len - 3u] == 't' &&
                      path[len - 2u] == 'a' &&
                      path[len - 1u] == 'l';
    if (isMetalSrc) {
        utf8 cand[512];
        bytes stemNoExt = len - 6u;
        if (mtlBuildMetallibPath(cand, sizeof(cand), nullptr, path, stemNoExt)) {
            ShaderBytes libBytes = Shader_loadFile((string) cand);
            if (ShaderBytes_isValid(&libBytes) &&
                mtlIsMetallibMagic(ShaderBytes_data(&libBytes), ShaderBytes_length(&libBytes))) {
                return libBytes;
            }
            ShaderBytes_destroy(&libBytes);
        }

        bytes baseStart = 0u;
        for (bytes i = 0u; i < stemNoExt; i++) {
            if (path[i] == '/' || path[i] == '\\')
                baseStart = i + 1u;
        }
        bytes baseLen = stemNoExt - baseStart;
        static const string prefixes[5] = {
            "worktree/build/shaders/",
            "build/shaders/",
            "cmake-build-debug/shaders/",
            "shaders/",
            ""
        };
        for (u32 k = 0u; k < 5u; k++) {
            if (!mtlBuildMetallibPath(cand, sizeof(cand), prefixes[k],
                                      path + baseStart, baseLen)) {
                continue;
            }
            ShaderBytes libBytes = Shader_loadFile((string) cand);
            if (ShaderBytes_isValid(&libBytes) &&
                mtlIsMetallibMagic(ShaderBytes_data(&libBytes), ShaderBytes_length(&libBytes))) {
                return libBytes;
            }
            ShaderBytes_destroy(&libBytes);
        }
    }

    return Shader_loadFile(path);
}

static id<MTLLibrary> mtlAcquireLibrary(MtlGraphicsContext *ctx, string path, bool *outOwned)
{
    if (!ctx || !path || !outOwned)
        return nil;

    u32 nCached = MtlGfx_cachedLibCount(ctx);
    for (u32 i = 0u; i < nCached; i++) {
        if (mtlPathEquals(MtlGfx_cachedLibPathAt(ctx, i), path)) {
            *outOwned = false;
            return MtlGfx_cachedLibAt(ctx, i);
        }
    }

    ShaderBytes loaded = mtlLoadShaderOrMetallib(path);
    if (!ShaderBytes_isValid(&loaded))
        return nil;

    NSError *err = nil;
    id<MTLLibrary> lib = nil;
    const u8 *rawData = ShaderBytes_data(&loaded);
    bytes rawLen = ShaderBytes_length(&loaded);
    if (mtlIsMetallibMagic(rawData, rawLen)) {
        dispatch_data_t dd = dispatch_data_create(rawData, rawLen,
                                                  dispatch_get_main_queue(),
                                                  DISPATCH_DATA_DESTRUCTOR_DEFAULT);
        if (dd != nil) {
            lib = [MtlGfx_device(ctx) newLibraryWithData:dd error:&err];
            dispatch_release(dd);
        }
    } else {
        NSString *src = [NSString stringWithUTF8String:(string) rawData];
        lib = [MtlGfx_device(ctx) newLibraryWithSource:src options:nil error:&err];
    }
    ShaderBytes_destroy(&loaded);
    if (lib == nil) {
        string desc = err != nil ? (string) [[err localizedDescription] UTF8String] : "unknown error";
        fprint(stderr, "mtlRegisterShader: shader load failed for ", path, ": ", desc);
        return nil;
    }

    if (nCached < MTL_MAX_CACHED_LIBS) {
        MtlGfx_setCachedLibAt(ctx, nCached, lib);
        MtlGfx_setCachedLibPathAt(ctx, nCached, path);
        MtlGfx_setCachedLibCount(ctx, nCached + 1u);
        *outOwned = false;
        return lib;
    }

    *outOwned = true;
    return lib;
}

static u32 mtlRegisterShader(any context, string path, string entryName, u32 stage)
{
    MtlGraphicsContext *ctx = (MtlGraphicsContext*) context;
    if (ctx == nullptr || path == nullptr || entryName == nullptr)
        return 0u;

    u32 count = MtlGfx_customCount(ctx);
    if (count >= MTL_MAX_CUSTOM_SHADERS)
        return 0u;

    bool ownedLib = false;
    id<MTLLibrary> lib = mtlAcquireLibrary(ctx, path, &ownedLib);
    if (lib == nil)
        return 0u;

    if (stage == 0u) {
        id<MTLRenderPipelineState> rpipe = mtlBuildRenderPipeline(
            MtlGfx_device(ctx), lib, entryName, MTLPixelFormatRGBA8Unorm_sRGB, false);
        id<MTLRenderPipelineState> spipe = mtlBuildRenderPipeline(
            MtlGfx_device(ctx), lib, entryName, MTLPixelFormatBGRA8Unorm_sRGB, false);
        id<MTLRenderPipelineState> hpipe = mtlBuildRenderPipeline(
            MtlGfx_device(ctx), lib, entryName, MTLPixelFormatRGBA16Float, false);
        if (ownedLib)
            [lib release];

        if (rpipe == nil || spipe == nil || hpipe == nil) {
            if (rpipe != nil)
                [rpipe release];

            if (spipe != nil)
                [spipe release];

            if (hpipe != nil)
                [hpipe release];

            return 0u;
        }
        MtlGfx_setRenderPipeAt(ctx, count, rpipe);
        MtlGfx_setSurfaceRenderPipeAt(ctx, count, spipe);
        MtlGfx_setHdrSurfaceRenderPipeAt(ctx, count, hpipe);
        MtlGfx_setCustomCount(ctx, count + 1u);
        return count + 1u;
    }

    if (stage == 3u) {
        id<MTLRenderPipelineState> mpipe = mtlBuildRenderPipeline(
            MtlGfx_device(ctx), lib, entryName, MTLPixelFormatRGBA8Unorm_sRGB, true);
        if (ownedLib)
            [lib release];

        if (mpipe == nil)
            return 0u;

        MtlGfx_setMeshRenderPipeAt(ctx, count, mpipe);
        MtlGfx_setCustomCount(ctx, count + 1u);
        return count + 1u;
    }

    id<MTLComputePipelineState> pipe = mtlBuildPipeline(MtlGfx_device(ctx), lib, entryName);
    if (ownedLib)
        [lib release];

    if (pipe == nil)
        return 0u;

    MtlGfx_setCustomPipeAt(ctx, count, pipe);
    MtlGfx_setCustomCount(ctx, count + 1u);
    return count + 1u;
}

static bool mtlIsMetalName(string s)
{
    if (s == nullptr)
        return false;

    return s[0] == 'm' && s[1] == 'e' && s[2] == 't' && s[3] == 'a' && s[4] == 'l' && s[5] == '\0';
}

static MtlGraphicsContext *MtlGraphicsContext_init(ImagePool pool)
{
    id<MTLDevice> dev = nil;
    id<MTLCommandQueue> queue = nil;
    bool ownsDevice = false;

    ImagePoolDriver poolDriver = ImagePool_driver(pool);
    if (mtlIsMetalName(poolDriver.name) && poolDriver.context != nullptr) {
        MtlPoolContext *pctx = (MtlPoolContext*) poolDriver.context;
        dev = MtlPoolContext_device(pctx);
        queue = MtlPoolContext_queue(pctx);
    } else {
        dev = MTLCreateSystemDefaultDevice();
        if (dev == nil)
            return nullptr;

        queue = [dev newCommandQueue];
        if (queue == nil) {
            [dev release];
            return nullptr;
        }
        ownsDevice = true;
    }

    id<MTLLibrary> lib = mtlLoadBuiltinLibrary(dev);
    if (lib == nil) {
        if (ownsDevice) {
            [queue release];
            [dev release];
        }
        THROW("MetalGraphicsDriver: failed to compile builtin MSL kernels");
        return nullptr;
    }

    id<MTLComputePipelineState> clearPipe = mtlBuildPipeline(dev, lib, "graphvex_clear_rgba8");
    id<MTLComputePipelineState> copyPipe = mtlBuildPipeline(dev, lib, "graphvex_copy_bytes");
    id<MTLComputePipelineState> copyToTexPipe = mtlBuildPipeline(dev, lib, "graphvex_copy_to_tex_rgba8");
    id<MTLComputePipelineState> presentPipe = mtlBuildPipeline(dev, lib, "graphvex_present_rgba8");
    id<MTLComputePipelineState> presentBackingRgbaPipe = mtlBuildPipeline(dev, lib, "graphvex_present_backing_rgba");
    id<MTLComputePipelineState> presentBackingNv12Pipe = mtlBuildPipeline(dev, lib, "graphvex_present_backing_nv12");
    id<MTLComputePipelineState> copyBackingRgbaPipe = mtlBuildPipeline(dev, lib, "graphvex_copy_backing_rgba");
    id<MTLComputePipelineState> copyBackingNv12Pipe = mtlBuildPipeline(dev, lib, "graphvex_copy_backing_nv12");

    MTLTextureDescriptor *dummyDesc = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                     width:1u
                                    height:1u
                                 mipmapped:NO];
    dummyDesc.storageMode = MTLStorageModeShared;
    dummyDesc.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> dummyTex = [dev newTextureWithDescriptor:dummyDesc];
    u8 zeroPx[16];
    memset(zeroPx, 0, sizeof(zeroPx));
    id<MTLBuffer> dummyBuf = [dev newBufferWithBytes:zeroPx length:sizeof(zeroPx) options:MTLResourceStorageModeShared];

    if (clearPipe == nil || copyPipe == nil || copyToTexPipe == nil || presentPipe == nil ||
        presentBackingRgbaPipe == nil || presentBackingNv12Pipe == nil ||
        copyBackingRgbaPipe == nil || copyBackingNv12Pipe == nil ||
        dummyTex == nil || dummyBuf == nil) {
        if (dummyBuf != nil)
            [dummyBuf release];
        if (dummyTex != nil)
            [dummyTex release];
        if (copyBackingNv12Pipe != nil)
            [copyBackingNv12Pipe release];
        if (copyBackingRgbaPipe != nil)
            [copyBackingRgbaPipe release];
        if (presentBackingNv12Pipe != nil)
            [presentBackingNv12Pipe release];
        if (presentBackingRgbaPipe != nil)
            [presentBackingRgbaPipe release];
        if (presentPipe != nil)
            [presentPipe release];
        if (copyToTexPipe != nil)
            [copyToTexPipe release];
        if (copyPipe != nil)
            [copyPipe release];
        if (clearPipe != nil)
            [clearPipe release];
        [lib release];
        if (ownsDevice) {
            [queue release];
            [dev release];
        }
        THROW("MetalGraphicsDriver: failed to build compute pipelines");
        return nullptr;
    }

    SecureMemoryArena *sa = Graphvex_secureArena();
    SecureHandle sh = SecureMemoryArena_alloc(sa, 0u, sizeof(MtlGraphicsContext));
    MtlGraphicsContext *ctx = SecureHandle_isValid(sh)
        ? (MtlGraphicsContext*) SecureMemoryArena_resolve(sa, sh)
        : nullptr;
    if (ctx == nullptr) {
        if (SecureHandle_isValid(sh))
            (discard) SecureMemoryArena_free(sa, sh);

        [dummyBuf release];
        [dummyTex release];
        [copyBackingNv12Pipe release];
        [copyBackingRgbaPipe release];
        [presentBackingNv12Pipe release];
        [presentBackingRgbaPipe release];
        [presentPipe release];
        [copyToTexPipe release];
        [copyPipe release];
        [clearPipe release];
        [lib release];
        if (ownsDevice) {
            [queue release];
            [dev release];
        }
        return nullptr;
    }
    memset(ctx, 0, sizeof *ctx);
    MtlGfx_setSelfHandle(ctx, sh);
    MtlGfx_setDevice(ctx, dev);
    MtlGfx_setQueue(ctx, queue);
    MtlGfx_setLibrary(ctx, lib);
    MtlGfx_setClearPipe(ctx, clearPipe);
    MtlGfx_setCopyPipe(ctx, copyPipe);
    MtlGfx_setCopyToTexPipe(ctx, copyToTexPipe);
    MtlGfx_setPresentPipe(ctx, presentPipe);
    MtlGfx_setPresentBackingRgbaPipe(ctx, presentBackingRgbaPipe);
    MtlGfx_setPresentBackingNv12Pipe(ctx, presentBackingNv12Pipe);
    MtlGfx_setCopyBackingRgbaPipe(ctx, copyBackingRgbaPipe);
    MtlGfx_setCopyBackingNv12Pipe(ctx, copyBackingNv12Pipe);
    MtlGfx_setDummyTex(ctx, dummyTex);
    MtlGfx_setDummyBuf(ctx, dummyBuf);
    MtlGfx_setOwnsDevice(ctx, ownsDevice);
    MTLDepthStencilDescriptor *dsRW = [[MTLDepthStencilDescriptor alloc] init];
    dsRW.depthCompareFunction = MTLCompareFunctionLessEqual;
    dsRW.depthWriteEnabled = YES;
    id<MTLDepthStencilState> depthStateRW = [dev newDepthStencilStateWithDescriptor:dsRW];
    [dsRW release];

    MTLDepthStencilDescriptor *dsRO = [[MTLDepthStencilDescriptor alloc] init];
    dsRO.depthCompareFunction = MTLCompareFunctionLessEqual;
    dsRO.depthWriteEnabled = NO;
    id<MTLDepthStencilState> depthStateRO = [dev newDepthStencilStateWithDescriptor:dsRO];
    [dsRO release];

    MtlGfx_setDepthStateRW(ctx, depthStateRW);
    MtlGfx_setDepthStateRO(ctx, depthStateRO);
    MtlGfx_setSurfaceOpaque(ctx, true);
    MtlGfx_setSurfaceScale(ctx, 1.0f);
    MtlGfx_setSurfaceLiveResize(ctx, false);
    MtlGfx_setSurfaceHdr(ctx, false);
    MtlGfx_setSurfaceHdrHeadroom(ctx, 1.0f);
    MtlGfx_setPresentIsHdr(ctx, false);
    MtlGfx_setPresentGate(ctx, [[MtlPresentGate alloc] init]);
    pthread_mutex_init(MtlGfx_backingLock(ctx), nullptr);
    return ctx;
}

;;CONSTRUCTOR
Graphics Graphics_metal(ImagePool pool)
{
    Graphics empty;
    empty.id = 0u;
    empty.pointer = nullptr;
    if (pool.pointer == nullptr || pool.pointer == FREED)
        return empty;

    MtlGraphicsContext *ctx = MtlGraphicsContext_init(pool);
    if (ctx == nullptr)
        return empty;

    GraphicsDriver driver;
    memset(&driver, 0, sizeof(GraphicsDriver));
    driver.name = "metal";
    driver.context = ctx;
    driver.registerShader = mtlRegisterShader;
    driver.submitCommands = mtlSubmitCommands;
    driver.submitOnLane = mtlSubmitOnLane;
    driver.submitToSurface = mtlSubmitToSurface;
    driver.presentImage = mtlPresentImage;
    driver.setSyncPresent = mtlSetSyncPresent;
    driver.setSurfacePurgeable = mtlSetSurfacePurgeable;
    driver.setSurfaceOpaque = mtlSetSurfaceOpaque;
    driver.setSurfaceScale = mtlSetSurfaceScale;
    driver.setSurfaceLiveResize = mtlSetSurfaceLiveResize;
    driver.setSurfaceHDR = mtlSetSurfaceHDR;
    driver.importBacking = mtlImportBacking;
    driver.allocBacking = mtlAllocBacking;
    driver.releaseBacking = mtlReleaseBacking;
    driver.setBackingPurgeable = mtlSetBackingPurgeable;
    driver.isBackingInUse = mtlIsBackingInUse;
    driver.attachPool = mtlAttachPool;
    driver.detachPool = mtlDetachPool;
    driver.destroyContext = mtlDestroyGraphicsContext;

    Graphics g = Graphics(pool, &driver);
    if (g.pointer == nullptr || g.pointer == FREED)
        mtlDestroyGraphicsContext(ctx);

    return g;
}
