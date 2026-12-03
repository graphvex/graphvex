#include "vex.h"
#include "core/vfn_internal.h"
#include "nio/graphvex_memory.h"

#include <string.h>

;;DEFINITION
/**
 * ============================================================================
 * DEFINITION: vfn (graphvex/api/core/vfn.c)
 * ============================================================================
 * Recorded GPU command buffer bound to a vthread command queue lane. Allows
 * independent CPU threads to record clear, copy, compute dispatch, 2D quad
 * draw, and 3D hardware mesh rasterization commands in parallel with zero
 * lock contention, then submit asynchronously via GraphicsCompute onto the
 * owning vthread's GPU queue.
 * ============================================================================
 */

;;OVERVIEW
/**
 * ============================================================================
 * CLASS: vfn (core/vfn.c)
 * ============================================================================
 * Lowercase opaque GPU command buffer paired with a vthread lane.
 *
 * --FIELDS-------------------------------
 * private  vthread          lane           borrows vthread, 1:1
 * private  Image           *target         borrows active target Image
 * private  GraphicsRect     scissor        active scissor rectangle
 * private  bool             scissorActive  true while scissor is set
 * private  GraphicsCommand *commands       owns command array, 1:N
 * private  u32              commandCount   number of recorded commands
 * private  u32              commandCap     allocated command capacity
 * private  SecureHandle     selfHandle     sandcastles state allocation
 * private  SecureHandle     cmdHandle      sandcastles command array allocation
 *
 * --CONSTRUCTORS-------------------------
 * public   vfn_1 / vfn_2                   allocates vfn command buffer
 *
 * --FUNCTIONS----------------------------
 * public   vfn_destroy                     releases command buffer and state
 * public   vfn_reset                       clears recorded count for reuse
 * public   vfn_clear / copy / dispatch     records GPU memory and compute ops
 * public   vfn_draw / drawMesh             records 2D quad and 3D mesh raster ops
 * private  vfnPushCommand                  grows buffer cold and appends command
 *
 * --GETTERS------------------------------
 * public   vfn_lane / graphics / target / commandCount / commands
 *
 * --SETTERS------------------------------
 * public   vfn_setTarget / setScissor / resetScissor
 * ============================================================================
 */

;;GETTER
static vthread vfnLaneField(const struct VFnState *s)
{
    if (!s)
        return nullptr;

    return (*s).lane;
}

;;SETTER
static fn vfnSetLaneField(struct VFnState *s, vthread lane)
{
    if (!s)
        return;

    (*s).lane = lane;
}

;;GETTER
static Image *vfnTargetField(const struct VFnState *s)
{
    if (!s)
        return nullptr;

    return (*s).target;
}

;;SETTER
static fn vfnSetTargetField(struct VFnState *s, Image *target)
{
    if (!s)
        return;

    (*s).target = target;
}

;;GETTER
static GraphicsRect vfnScissorField(const struct VFnState *s)
{
    if (!s)
        return GraphicsRect_0();

    return (*s).scissor;
}

;;GETTER
static bool vfnScissorActiveField(const struct VFnState *s)
{
    if (!s)
        return false;

    return (*s).scissorActive;
}

;;SETTER
static fn vfnSetScissorFields(struct VFnState *s, GraphicsRect r, bool active)
{
    if (!s)
        return;

    (*s).scissor = r;
    (*s).scissorActive = active;
}

;;GETTER
static GraphicsCommand *vfnCommandsField(const struct VFnState *s)
{
    if (!s)
        return nullptr;

    return (*s).commands;
}

;;SETTER
static fn vfnSetCommandsField(struct VFnState *s, GraphicsCommand *cmds)
{
    if (!s)
        return;

    (*s).commands = cmds;
}

;;GETTER
static u32 vfnCountField(const struct VFnState *s)
{
    if (!s)
        return 0u;

    return (*s).commandCount;
}

;;SETTER
static fn vfnSetCountField(struct VFnState *s, u32 count)
{
    if (!s)
        return;

    (*s).commandCount = count;
}

;;GETTER
static u32 vfnCapField(const struct VFnState *s)
{
    if (!s)
        return 0u;

    return (*s).commandCap;
}

;;SETTER
static fn vfnSetCapField(struct VFnState *s, u32 cap)
{
    if (!s)
        return;

    (*s).commandCap = cap;
}

;;GETTER
static SecureHandle vfnSelfHandleField(const struct VFnState *s)
{
    if (!s)
        return SecureHandle_zero();

    return (*s).selfHandle;
}

;;SETTER
static fn vfnSetSelfHandleField(struct VFnState *s, SecureHandle h)
{
    if (!s)
        return;

    (*s).selfHandle = h;
}

;;GETTER
static SecureHandle vfnCmdHandleField(const struct VFnState *s)
{
    if (!s)
        return SecureHandle_zero();

    return (*s).cmdHandle;
}

;;SETTER
static fn vfnSetCmdHandleField(struct VFnState *s, SecureHandle h)
{
    if (!s)
        return;

    (*s).cmdHandle = h;
}

static GraphicsCommand *vfnAllocCommands(u32 cap, SecureHandle *outHandle)
{
    SecureMemoryArena *sa = Graphvex_secureArena();
    if (!sa || cap == 0u)
        return nullptr;

    SecureHandle h = SecureMemoryArena_alloc(sa, 0u, (bytes) cap * sizeof(GraphicsCommand));
    if (!SecureHandle_isValid(h))
        return nullptr;

    if (outHandle)
        *outHandle = h;

    return (GraphicsCommand*) SecureMemoryArena_resolve(sa, h);
}

static bool vfnEnsureCap(vfn self, u32 needed)
{
    u32 cap = vfnCapField(self);
    if (needed <= cap)
        return true;

    u32 nextCap = cap > 0u ? cap * 2u : VFN_DEFAULT_CMD_CAP;
    while (nextCap < needed)
        nextCap *= 2u;

    SecureHandle nextHandle = SecureHandle_zero();
    GraphicsCommand *next = vfnAllocCommands(nextCap, &nextHandle);
    if (!next)
        return false;

    GraphicsCommand *old = vfnCommandsField(self);
    SecureHandle oldHandle = vfnCmdHandleField(self);
    u32 count = vfnCountField(self);
    if (old && count > 0u)
        memcpy(next, old, (bytes) count * sizeof(GraphicsCommand));

    if (SecureHandle_isValid(oldHandle))
        (discard) SecureMemoryArena_free(Graphvex_secureArena(), oldHandle);

    vfnSetCommandsField(self, next);
    vfnSetCmdHandleField(self, nextHandle);
    vfnSetCapField(self, nextCap);
    return true;
}

;;GETTER
static GraphicsCommandKind vfnCmdKind(const GraphicsCommand *cmd)
{
    if (!cmd)
        return GRAPHICS_CMD_NONE;

    return (*cmd).kind;
}

static bool vfnPushCommand(vfn self, const GraphicsCommand *cmd)
{
    if (!self || !cmd || vfnCmdKind(cmd) == GRAPHICS_CMD_NONE)
        return false;

    u32 count = vfnCountField(self);
    if (!vfnEnsureCap(self, count + 1u))
        return false;

    GraphicsCommand *cmds = vfnCommandsField(self);
    cmds[count] = *cmd;
    vfnSetCountField(self, count + 1u);
    return true;
}

;;SETTER
static fn vfnFillTarget(GraphicsCommand *cmd, const Image *target)
{
    if (!cmd || !target)
        return;

    (*cmd).target = *target;
    if (Image_isGraphics(target)) {
        const GraphicsImage *gi = Image_asGraphicsConst(target);
        (*cmd).targetData = GraphicsImage_data(gi);
        (*cmd).targetBackingSlot = 0u;
    } else if (Image_isBacking(target)) {
        const GraphicsBackingImage *bi = Image_asBackingConst(target);
        (*cmd).targetData = 0u;
        (*cmd).targetBackingSlot = GraphicsBackingImage_backingSlot(bi);
    }
}

;;SETTER
static fn vfnFillSource(GraphicsCommand *cmd, const Image *source)
{
    if (!cmd || !source)
        return;

    (*cmd).source = *source;
    if (Image_isGraphics(source)) {
        const GraphicsImage *gi = Image_asGraphicsConst(source);
        (*cmd).sourceData = GraphicsImage_data(gi);
        (*cmd).sourceBackingSlot = 0u;
    } else if (Image_isBacking(source)) {
        const GraphicsBackingImage *bi = Image_asBackingConst(source);
        (*cmd).sourceData = 0u;
        (*cmd).sourceBackingSlot = GraphicsBackingImage_backingSlot(bi);
    }
}

;;CONSTRUCTOR
vfn vfn_2(vthread lane, u32 initialCapacity)
{
    if (!lane)
        return nullptr;

    u32 cap = initialCapacity > 0u ? initialCapacity : VFN_DEFAULT_CMD_CAP;
    SecureMemoryArena *sa = Graphvex_secureArena();
    if (!sa)
        return nullptr;

    SecureHandle selfHandle = SecureMemoryArena_alloc(sa, 0u, sizeof(struct VFnState));
    if (!SecureHandle_isValid(selfHandle))
        return nullptr;

    struct VFnState *s = (struct VFnState*) SecureMemoryArena_resolve(sa, selfHandle);
    if (!s) {
        (discard) SecureMemoryArena_free(sa, selfHandle);
        return nullptr;
    }
    memset(s, 0, sizeof(struct VFnState));
    vfnSetSelfHandleField(s, selfHandle);

    SecureHandle cmdHandle = SecureHandle_zero();
    GraphicsCommand *cmds = vfnAllocCommands(cap, &cmdHandle);
    if (!cmds) {
        (discard) SecureMemoryArena_free(sa, selfHandle);
        return nullptr;
    }

    vfnSetLaneField(s, lane);
    vfnSetTargetField(s, nullptr);
    vfnSetScissorFields(s, GraphicsRect_0(), false);
    vfnSetCommandsField(s, cmds);
    vfnSetCmdHandleField(s, cmdHandle);
    vfnSetCountField(s, 0u);
    vfnSetCapField(s, cap);
    return s;
}

;;CONSTRUCTOR
vfn vfn_1(vthread lane)
{
    return vfn_2(lane, VFN_DEFAULT_CMD_CAP);
}

;;DECONSTRUCT
fn vfn_destroy(vfn self)
{
    if (!self)
        return;

    SecureHandle cmdHandle = vfnCmdHandleField(self);
    SecureHandle selfHandle = vfnSelfHandleField(self);
    SecureMemoryArena *sa = Graphvex_secureArena();
    if (sa && SecureHandle_isValid(cmdHandle))
        (discard) SecureMemoryArena_free(sa, cmdHandle);

    if (sa && SecureHandle_isValid(selfHandle))
        (discard) SecureMemoryArena_free(sa, selfHandle);
}

fn vfn_reset(vfn self)
{
    if (!self)
        return;

    vfnSetCountField(self, 0u);
    vfnSetTargetField(self, nullptr);
    vfnSetScissorFields(self, GraphicsRect_0(), false);
}

fn vfn_setTarget(vfn self, Image *target)
{
    vfnSetTargetField(self, target);
}

Image *vfn_target(vfn self)
{
    return vfnTargetField(self);
}

fn vfn_setScissor(vfn self, i32 x0, i32 y0, i32 x1, i32 y1)
{
    vfnSetScissorFields(self, GraphicsRect_4(x0, y0, x1, y1), true);
}

fn vfn_resetScissor(vfn self)
{
    vfnSetScissorFields(self, GraphicsRect_0(), false);
}

bool vfn_clear(vfn self, u32 colorRGBA)
{
    Image *target = vfnTargetField(self);
    if (!self || !Image_isValid(target))
        return false;

    GraphicsCommand cmd;
    memset(&cmd, 0, sizeof(GraphicsCommand));
    cmd.kind = GRAPHICS_CMD_CLEAR;
    vfnFillTarget(&cmd, target);
    cmd.scissor = vfnScissorActiveField(self) ? vfnScissorField(self) : GraphicsRect_0();
    cmd.clearColorRGBA = colorRGBA;
    return vfnPushCommand(self, &cmd);
}

bool vfn_copy(vfn self, GraphicsImage *dst, i32 dstX, i32 dstY, const Image *src)
{
    if (!self || !GraphicsImage_isValid(dst) || !Image_isValid(src))
        return false;

    GraphicsCommand cmd;
    memset(&cmd, 0, sizeof(GraphicsCommand));
    cmd.kind = GRAPHICS_CMD_COPY;
    vfnFillTarget(&cmd, GraphicsImage_imageConst(dst));
    vfnFillSource(&cmd, src);
    cmd.scissor = vfnScissorActiveField(self) ? vfnScissorField(self) : GraphicsRect_0();
    cmd.dstX = dstX;
    cmd.dstY = dstY;
    return vfnPushCommand(self, &cmd);
}

bool vfn_dispatch(vfn self, u32 shaderId, const Image *source,
                  u32 gridX, u32 gridY, u32 gridZ,
                  vpointer uniformAddr, bytes uniformBytes)
{
    if (!self || shaderId == 0u || gridX == 0u || gridY == 0u || gridZ == 0u)
        return false;

    GraphicsCommand cmd;
    memset(&cmd, 0, sizeof(GraphicsCommand));
    cmd.kind = GRAPHICS_CMD_DISPATCH;
    cmd.shaderId = shaderId;
    Image *target = vfnTargetField(self);
    if (target)
        vfnFillTarget(&cmd, target);

    if (source)
        vfnFillSource(&cmd, source);

    cmd.scissor = vfnScissorActiveField(self) ? vfnScissorField(self) : GraphicsRect_0();
    cmd.gridX = gridX;
    cmd.gridY = gridY;
    cmd.gridZ = gridZ;
    cmd.uniformAddr = uniformAddr;
    cmd.uniformBytes = uniformBytes;
    return vfnPushCommand(self, &cmd);
}

bool vfn_draw(vfn self, u32 shaderId, const Image *source,
              vpointer vertexAddr, vpointer indexAddr, u32 count,
              vpointer uniformAddr, bytes uniformBytes)
{
    if (!self || shaderId == 0u || vertexAddr == 0u || count == 0u)
        return false;

    GraphicsCommand cmd;
    memset(&cmd, 0, sizeof(GraphicsCommand));
    cmd.kind = GRAPHICS_CMD_DRAW;
    cmd.shaderId = shaderId;
    Image *target = vfnTargetField(self);
    if (target)
        vfnFillTarget(&cmd, target);

    if (source)
        vfnFillSource(&cmd, source);

    cmd.scissor = vfnScissorActiveField(self) ? vfnScissorField(self) : GraphicsRect_0();
    cmd.vertexAddr = vertexAddr;
    cmd.indexAddr = indexAddr;
    cmd.drawCount = count;
    cmd.uniformAddr = uniformAddr;
    cmd.uniformBytes = uniformBytes;
    return vfnPushCommand(self, &cmd);
}

bool vfn_drawMesh(vfn self, u32 shaderId,
                  vpointer vertexAddr, u32 vertexCount,
                  vpointer indexAddr, u32 indexCount,
                  vpointer uniformAddr, bytes uniformBytes,
                  vpointer auxAddr, bytes auxBytes,
                  u32 meshFlags)
{
    Image *target = vfnTargetField(self);
    if (!self || shaderId == 0u || vertexAddr == 0u || !Image_isValid(target))
        return false;

    if (vertexCount == 0u && indexCount == 0u)
        return false;

    GraphicsCommand cmd;
    memset(&cmd, 0, sizeof(GraphicsCommand));
    cmd.kind = GRAPHICS_CMD_DRAW_MESH;
    cmd.shaderId = shaderId;
    vfnFillTarget(&cmd, target);
    cmd.scissor = vfnScissorActiveField(self) ? vfnScissorField(self) : GraphicsRect_0();
    cmd.vertexAddr = vertexAddr;
    cmd.vertexCount = vertexCount;
    cmd.indexAddr = indexAddr;
    cmd.indexCount = indexCount;
    cmd.uniformAddr = uniformAddr;
    cmd.uniformBytes = uniformBytes;
    cmd.auxAddr = auxAddr;
    cmd.auxBytes = auxBytes;
    cmd.meshFlags = meshFlags;
    return vfnPushCommand(self, &cmd);
}

vthread vfn_lane(vfn self)
{
    return vfnLaneField(self);
}

Graphics *vfn_graphics(vfn self)
{
    return vthread_graphics(vfnLaneField(self));
}

u32 vfn_commandCount(vfn self)
{
    return vfnCountField(self);
}

const GraphicsCommand *vfn_commands(vfn self)
{
    return vfnCommandsField(self);
}
