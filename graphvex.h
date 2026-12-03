#ifndef GRAPHVEX_H
#define GRAPHVEX_H

/**
 * graphvex.h, the one include door of the graphvex GPU API.
 *
 * Tier: core (GPU Driver). Owns backend-agnostic GPU primitives and the four
 * drivers (vulkan, metal, direct, wgpu). Never exposes vendor handles in public
 * headers. Drawing vocabulary and UI composition belong to collage; retained
 * 2D/3D scenes belong to meld.
 */

#include "vio/vio.h"
#include "core/core.h"
#include "shader/shader.h"
#include "image/image.h"
#include "core/vthread.h"
#include "core/vfn.h"
#include "core/graphics_compute.h"

#endif
