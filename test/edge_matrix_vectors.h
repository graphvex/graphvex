#ifndef GRAPHVEX_API_TEST_EDGE_MATRIX_VECTORS_H
#define GRAPHVEX_API_TEST_EDGE_MATRIX_VECTORS_H

#include "vex.h"

#define EDGE_GRAPHVEX_API_PAIRWISE_COUNT 38u

/**
 * Generated t=2 pairwise covering array for preset 'graphvex-api'.
 * Full (2+e)^k space: 2000 | 2^k core: 32 | pairwise vectors: 38.
 *
 * u8 arenaKindMode  - 0=off_main, 1=on_geom, 2=buffer_arena, 3=shader_arena, 4=secure_arena
 * u8 imageDimsMode  - 0=off_64x64, 1=on_256x128, 2=zero_dims, 3=oversize_dims
 * u8 bufferOpMode   - 0=off_empty, 1=on_upload, 2=null_data, 3=zero_bytes, 4=oob_offset
 * u8 rectBoundsMode - 0=off_valid, 1=on_offset, 2=neg_size, 3=nan_rect, 4=inf_rect
 * u8 colorValMode   - 0=off_black, 1=on_rgba, 2=nan_channel, 3=over_one
 */
typedef struct GraphvexApiEdgeVector {
    u8 arenaKindMode;
    u8 imageDimsMode;
    u8 bufferOpMode;
    u8 rectBoundsMode;
    u8 colorValMode;
} GraphvexApiEdgeVector;

/**
 * Covering array of 38 t=2 pairwise vectors for preset 'graphvex-api'.
 */
static const GraphvexApiEdgeVector g_graphvexApiEdgePairwise[EDGE_GRAPHVEX_API_PAIRWISE_COUNT] = {
    { 3, 3, 0, 4, 0 },
    { 2, 0, 3, 1, 3 },
    { 0, 1, 2, 4, 2 },
    { 1, 2, 0, 2, 1 },
    { 1, 1, 4, 3, 0 },
    { 4, 0, 1, 3, 1 },
    { 4, 3, 2, 2, 3 },
    { 0, 2, 1, 1, 0 },
    { 4, 2, 4, 0, 2 },
    { 2, 3, 1, 0, 1 },
    { 3, 2, 1, 3, 3 },
    { 0, 3, 3, 2, 2 },
    { 3, 1, 3, 1, 1 },
    { 2, 1, 0, 2, 0 },
    { 1, 2, 4, 4, 3 },
    { 3, 0, 2, 2, 2 },
    { 1, 1, 3, 0, 3 },
    { 3, 0, 2, 0, 0 },
    { 0, 0, 0, 4, 1 },
    { 4, 3, 2, 1, 1 },
    { 4, 3, 3, 4, 0 },
    { 1, 0, 0, 3, 2 },
    { 0, 3, 4, 3, 3 },
    { 2, 2, 4, 1, 2 },
    { 2, 2, 2, 3, 0 },
    { 1, 1, 1, 2, 1 },
    { 1, 3, 3, 1, 2 },
    { 0, 0, 4, 4, 1 },
    { 0, 1, 1, 4, 2 },
    { 4, 0, 0, 0, 3 },
    { 4, 1, 3, 3, 2 },
    { 3, 2, 4, 1, 1 },
    { 1, 2, 2, 4, 0 },
    { 3, 0, 0, 1, 2 },
    { 0, 3, 4, 0, 0 },
    { 2, 2, 3, 0, 0 },
    { 2, 2, 0, 4, 0 },
    { 4, 1, 4, 2, 1 }
};

#endif
