#ifndef GRAPHVEX_CORE_VFN_INTERNAL_H
#define GRAPHVEX_CORE_VFN_INTERNAL_H

#include "core/vfn.h"
#include "sandcastles/nio/nio.h"

enum {
    VFN_DEFAULT_CMD_CAP = 128u
};

/**
 * Backing state for an opaque lowercase vfn GPU command buffer handle.
 *
 * vthread lane              - borrowed owning vthread command queue lane
 * Image *target             - active target Image for subsequent commands
 * GraphicsRect scissor      - active scissor rectangle
 * bool scissorActive        - true when scissor is active
 * GraphicsCommand *commands - owned recorded command array in secure arena
 * u32 commandCount          - number of recorded commands
 * u32 commandCap            - allocated command slot capacity
 * SecureHandle selfHandle   - sandcastles backing handle for VFnState
 * SecureHandle cmdHandle    - sandcastles backing handle for commands array
 */
struct VFnState {
    vthread lane;
    Image *target;
    GraphicsRect scissor;
    bool scissorActive;
    GraphicsCommand *commands;
    u32 commandCount;
    u32 commandCap;
    SecureHandle selfHandle;
    SecureHandle cmdHandle;
};

#endif
