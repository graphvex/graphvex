#ifndef GRAPHVEX_CORE_VFN_H
#define GRAPHVEX_CORE_VFN_H

/**
 * core/vfn.h -- lowercase vfn handle representing a recorded GPU command
 * buffer bound to a vthread command queue lane (MTLCommandBuffer /
 * VkCommandBuffer / ID3D12GraphicsCommandList).
 *
 * Just as fn is a CPU function, vfn is a recorded GPU function: threads record
 * clear, copy, compute dispatch, 2D quad draw, and 3D hardware mesh raster
 * commands into their own vfn without lock contention, then submit through
 * GraphicsCompute onto the owning vthread's GPU queue.
 */

#include "vex.h"
#include "core/vthread.h"

;;CLASSNAME("vfn")

typedef struct VFnState *vfn;

vfn vfn_1(vthread lane);
vfn vfn_2(vthread lane, u32 initialCapacity);
#define vfn(...) CONSTRUCTOR_DISPATCH(vfn, __VA_ARGS__)
fn vfn_destroy(vfn self);

fn vfn_reset(vfn self);
fn vfn_setTarget(vfn self, Image *target);
Image *vfn_target(vfn self);
fn vfn_setScissor(vfn self, i32 x0, i32 y0, i32 x1, i32 y1);
fn vfn_resetScissor(vfn self);

bool vfn_clear(vfn self, u32 colorRGBA);
bool vfn_copy(vfn self, GraphicsImage *dst, i32 dstX, i32 dstY, const Image *src);
bool vfn_dispatch(vfn self, u32 shaderId, const Image *source,
                  u32 gridX, u32 gridY, u32 gridZ,
                  vpointer uniformAddr, bytes uniformBytes);
bool vfn_draw(vfn self, u32 shaderId, const Image *source,
              vpointer vertexAddr, vpointer indexAddr, u32 count,
              vpointer uniformAddr, bytes uniformBytes);
bool vfn_drawMesh(vfn self, u32 shaderId,
                  vpointer vertexAddr, u32 vertexCount,
                  vpointer indexAddr, u32 indexCount,
                  vpointer uniformAddr, bytes uniformBytes,
                  vpointer auxAddr, bytes auxBytes,
                  u32 meshFlags);

vthread vfn_lane(vfn self);
Graphics *vfn_graphics(vfn self);
u32 vfn_commandCount(vfn self);
const GraphicsCommand *vfn_commands(vfn self);

#endif
