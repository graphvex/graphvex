# graphvex

First-class GPU graphics, 2D image backing, raw `IOSurface` presentation, and `#discrete` MRT rendering for Vex under the `vex.graphics.*` namespace.

```bash
python3 tools/vexlang lint library/graphvex/VertexCompute.vex library/graphvex/FragmentFunction.vex library/graphvex/FragmentCompute.vex library/graphvex/GraphicsRenderer.vex library/graphvex/test/GraphicsRendererTest.vex
python3 tools/vexlang check library/graphvex/test/GraphicsRendererTest.vex
```

## Problem / Purpose

Modern graphics APIs punish duplicate devices, duplicate command queues, and opaque swapchain layers that stretch frames during live window resize. `graphvex` owns the Vex graphics stack from the raw OS/GPU boundary (`Metal.vex`, `IOSurface`, plain `CALayer`) up through a static, thread-safe `GraphicsRenderer` and first-class `#discrete` vertex/fragment shaders, without dragging `CAMetalLayer`, swapchains, or legacy C shims into user code.

All files in this repository declare `#package vex.graphics.*` and compile into the unified Vex VDK via `#package` / `#import` resolution (never directory-coupled `core.*` or `graphvex.*` imports).

## Architecture

### Public API (`vex.graphics`)

| File | Role |
| --- | --- |
| `Raster.vex` | Concrete 2D pixel data + metadata container (`width`, `height`, `strideBytes`, `format`, `bounds`, `array<u8> pixels`, `u8[] viewSlice`) with zero-copy `view`, `scissor`, `getPixel`/`setPixel`, `getColor`/`setColor`, and `clear`. |
| `Image.vex` | Concrete paged CPU/SSD image composing `Raster data` + GPU bindless slot hooks, delegating zero-copy `view`, `scissor`, and pixel/color access. |
| `GraphicsDevice.vex` | Process-wide singleton (`GraphicsDevice.shared()`) owning one GPU device and one command queue per process. |
| `GraphicsBuffer.vex` | Typed GPU buffer (`Storage`, `Vertex`, `Index`, `Uniform`) with upload/readback and explicit `deconstruct`. |
| `GraphicsImage.vex` | Concrete GPU virtual image backed by `BackingImage` + `virtual<array<u8>> gpuPixels`, zero-copy `view` with generational slot validation, `Image` round-trip (`construct(Image)` / `toImage()`), `scissor(...)`, `scissorToSurface(...)`, and dual CPU/`#discrete` `getColor(x, y)` + `sample(u, v)`. |
| `GraphicsSurface.vex` | Window-attached presentation target backed by `BackingSurface` (ping-pong `IOSurface`, no `CAMetalLayer`, no swapchain). Paired with `Window` inside `vex.darling.frame.Frame`. |
| `GraphicsCompute.vex` | General-purpose `#discrete` compute dispatch. |
| `VertexCompute.vex` | First-class `#discrete` vertex stage (`VertexCompute(fn)` for general or `mat4 mvp`-projected `#discrete` functions; `vec3<f32>` auto-promotes with `w = 1.0f`; zero raw shader strings). |
| `FragmentFunction.vex` | Pairs one target `GraphicsImage` with one `#discrete` fragment function and optional `blendMode` (`FragmentFunction(image, fn[, blendMode])`). |
| `FragmentCompute.vex` | Bundles 1 to 8 `FragmentFunction` targets (`FragmentCompute(f0, f1, ...)`) into a single hardware MRT fragment stage. |
| `GraphicsRenderer.vex` | Static utility renderer with a `SpinLock`-guarded 64-entry PSO cache, `setVertexCompute(vert)` / `setFragmentCompute(frag)` single-pass MRT merging (`_vex_mrt_frag`, up to 8 targets), `setFragmentTexture(slot, image)` / `clearFragmentTextures()` fragment texture binding, single-writer alias rejection, and bounded `render(...)` / `renderInstanced(...)` overloads. |
| `Window.vex` | OS window wrapper migrated off `CAMetalLayer` onto plain `CALayer` + `BackingSurface`. |
| `Color.vex`, `PixelFormat.vex`, `GraphicsBackend.vex` | Color math, pixel format enum, and backend selector (`Auto`, `Metal`, `Vulkan`, `Cpu`). |

### Internal & Supporting Directories

- `backing/` (`vex.graphics.backing`): `BackingImage` (OS-handled RAM/IOSurface/Vulkan backing: contiguous 1024-slot dense table, `MTLStorageModeShared` = `0`, `usage = 7`, GPU blit / CPU fallback `scissor`) and `BackingSurface` (ping-pong `IOSurfaceRef` on plain `CALayer` with `kCAGravityTopLeft`, exact `backingScaleFactor`, disabled implicit actions, and synchronous `CATransaction` + `flush` on every resize step).
- `native/` (`vex.graphics.native`): `Metal.vex` -- pure Vex Objective-C runtime bridge (`vex.lang.ObjC`) for Metal device/queue, `IOSurface`, blit scissor, and MRT render pipeline/pass encoding (including fragment texture slot binding).
- `shader/` (`vex.graphics.shader`): Shader IR, validation, and frontend/backend utilities (`Msl`, `Glsl`, `Hlsl`, `Wgsl`, `Spirv`, `Discrete`).
- `core/`, `image/`: Migrated higher-level surface helpers and `ImageIO.vex` (`read`/`write` for `GraphicsImage`, `readImage`/`writeImage` for `Image`).
- `test/`, `tests/`: `GraphicsRendererTest.vex` (1-vertex to 3-fragment MRT, bounded `render`, `GraphicsImage.scissor`, alias rejection), `test/raster/RasterImageTest.vex` (`Raster`/`Image`/`GraphicsImage` zero-copy views + `#discrete` AIR texture read/sample), plus migrated `FireTest.vex` and `StormTest.vex`.

## Future Work

`graphvex` is the foundation for porting the rest of the vexgraph ecosystem into native Vex packages under `vex.*`:

- **`datamosh` -> `vex.graphics.video`**: Hardware video decode/stream frame handoff landing directly into `BackingImage` / `IOSurface` so video frames bind straight into `GraphicsRenderer` and `GraphicsImage.scissor` with zero CPU copy.
- **`ramon` -> `vex.physics`**: Independent physics package (springs, scroll physics, motion, collision) kept separate from GPU/Metal state so both UI (`vex.darling`) and 2D/3D scenes can import it directly.
- **`meld` -> `vex.graphics.scene`**: Scene graph, lights, cameras, materials, and meshes built above `vex.graphics` so 3D/scene rendering stays decoupled from the core GPU device and MRT layer.
- **UI layer**: Continued Vex ports for `vex.darling` and compositor on top of `GraphicsImage`, `GraphicsSurface`, and `GraphicsRenderer`.
- **Cross-platform `BackingSurface`**: X11/Wayland/Win32 shared-memory or headless presentation paths matching the macOS `IOSurface` contract without introducing a swapchain abstraction.

## Scope and Limitations

- **No `CAMetalLayer`, no swapchain:** Presentation uses raw ping-pong `IOSurfaceRef`s bound to a plain `CALayer` on macOS.
- **No tessellation or geometry shaders:** Geometry generation belongs in `GraphicsCompute` writing into a `GraphicsBuffer` read by `VertexCompute`.
- **Single-writer per render pass:** Binding the same `GraphicsImage` twice in one `GraphicsRenderer.setFragmentCompute(...)` pass is rejected; concurrent passes from separate threads targeting the same `GraphicsImage` require caller synchronization.
- **What `graphvex` refuses to own:** Windowed widget trees, layout, theming (`vex.darling`), and physics/time-stepping (`vex.physics`).
