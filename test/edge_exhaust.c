#include "vex.h"
#include "graphvex.h"
#include "vio/vio.h"
#include "nio/graphvex_memory.h"
#include "test/edge_exhaust.h"
#include "test/edge_matrix_vectors.h"
#include "re/nio/mem.h"
#include "re/primitive/vex-string.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#if !defined(VEX_PLATFORM_WINDOWS_X86_64) && !defined(VEX_PLATFORM_WINDOWS_ARM64)
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>
#endif

;;DEFINITION
/**
 * ============================================================================
 * DEFINITION: GraphvexApiEdgeExhaust
 * ============================================================================
 * 4-tier (2 + e)^k combinatorial exhaustion, poison-value, seeded chaos, and
 * CVE memory-fault verification harness for vex/graphvex/api (ImagePool,
 * ImageArena, Graphics, GraphicsImage, Image_fitRect, ColorRGBA, and
 * Graphvex_arena).
 * ============================================================================
 */

;;OVERVIEW
/**
 * ============================================================================
 * MODULE: GraphvexApiEdgeExhaust (vex/graphvex/api/test/edge_exhaust.c)
 * ============================================================================
 * --FUNCTIONS----------------------------
 * public   GraphvexApiEdgeExhaust_runAll   executes all 4 exhaustion tiers
 * private  gaEdgeRandU32(...)              deterministic xorshift64 PRNG
 * private  gaEdgeRunVector(...)            verifies one 5-axis feature vector
 * private  gaEdgeTestPoisonSweeps()        runs Tier 2 domain poison sweeps
 * private  gaEdgeAssertAbortWithTip(...)   fork() SIGABRT + tip: CVE death test
 * private  gaEdgeTestCveProbes()           runs Tier 4 CVE memory-fault probes
 * private  gaEdgeParseSeed(...)            parses --edge-seed CLI override
 * ============================================================================
 */

/**
 * Deterministic xorshift64* PRNG for reproducible Tier 3 chaos sampling.
 * @param state pointer to 64-bit PRNG state
 * @return next 32-bit pseudorandom value
 */
static u32 gaEdgeRandU32(u64 *state)
{
    u64 x = *state;

    if(x == 0u)
        x = 0x9E3779B97F4A7C15ull;

    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    *state = x;

    return (u32) ((x * 0x2545F4914F6CDD1Dull) >> 32);
}

/**
 * Executes one 5-axis combinatorial vector across Graphvex arenas, image
 * dimensions, buffer ops, rect bounds, and color packing.
 * @param pool    software ImagePool
 * @param arena   shared ImageArena
 * @param g       Graphics instance
 * @param arenaM  arena_kind state index (0..4)
 * @param imgM    image_dims state index (0..3)
 * @param bufM    buffer_op state index (0..4)
 * @param rectM   rect_bounds state index (0..4)
 * @param colorM  color_val state index (0..3)
 * @return true when all invariants hold
 */
static bool gaEdgeRunVector(ImagePool pool, ImageArena arena, Graphics g,
                            u8 arenaM, u8 imgM, u8 bufM, u8 rectM, u8 colorM)
{
    MemoryArena *cpuArena = Graphvex_arena();
    if(arenaM == 1u)
        cpuArena = Graphvex_geomArena();
    else if(arenaM == 2u)
        cpuArena = Graphvex_bufferArena();
    else if(arenaM == 3u)
        cpuArena = Graphvex_shaderArena();

    if(!cpuArena)
        return false;

    if(arenaM == 4u)
    {
        SecureMemoryArena *sa = Graphvex_secureArena();
        if(!sa)
            return false;
        SecureHandle sh = SecureMemoryArena_alloc(sa, 1u, 64u);
        if(!SecureHandle_isValid(sh))
            return false;
        (discard) SecureMemoryArena_free(sa, sh);
    }
    else
    {
        any blk = MemoryArena_alloc(cpuArena, 0x701u, 32u);
        if(!blk)
            return false;
        (discard) MemoryArena_free(cpuArena, blk);
    }

    u32 w = 64u;
    u32 h = 64u;
    if(imgM == 1u)
    {
        w = 128u;
        h = 64u;
    }
    else if(imgM == 2u)
    {
        w = 0u;
        h = 0u;
    }
    else if(imgM == 3u)
    {
        w = 8192u;
        h = 8192u;
    }

    GraphicsImage img = GraphicsImage(g, arena, w, h, PIXEL_FORMAT_RGBA8_UNORM);
    if(imgM <= 1u && !GraphicsImage_isValid(&img))
        return false;

    if(imgM == 2u && GraphicsImage_isValid(&img))
        return false;

    if(bufM == 1u)
    {
        vpointer vp = ImageArena_alloc(arena, 256u, 32u);
        if(vp == 0u)
            return false;
        u32 sample[8] = { 1u, 2u, 3u, 4u, 5u, 6u, 7u, 8u };
        if(!ImageMemory_write(pool, vp, sample, sizeof(sample)))
            return false;
        ImageArena_free(arena, vp);
    }
    else if(bufM == 2u)
    {
        if(ImageMemory_write(pool, 0u, nullptr, 16u))
            return false;
    }
    else if(bufM == 3u)
    {
        (discard) ImageArena_alloc(arena, 0u, 32u);
    }
    else if(bufM == 4u)
    {
        if(ImageMemory_contains(pool, (vpointer) 0xFFFFFFFFFFFFull, 64u))
            return false;
    }

    if(GraphicsImage_isValid(&img))
    {
        f32 dx = 0.0f;
        f32 dy = 0.0f;
        f32 dw = 100.0f;
        f32 dh = 100.0f;
        if(rectM == 1u)
        {
            dx = 10.0f;
            dy = 20.0f;
        }
        else if(rectM == 2u)
        {
            dw = -50.0f;
            dh = -50.0f;
        }
        else if(rectM == 3u)
        {
            dw = NAN;
            dh = NAN;
        }
        else if(rectM == 4u)
        {
            dw = INFINITY;
            dh = -INFINITY;
        }
        f32 fx = 0.0f;
        f32 fy = 0.0f;
        f32 fw = 0.0f;
        f32 fh = 0.0f;
        Image_fitRect(GraphicsImage_imageConst(&img), dx, dy, dw, dh, &fx, &fy, &fw, &fh);
    }

    u32 rgba = COLOR_BLACK_RGBA;
    if(colorM == 1u)
        rgba = ColorRGBA_pack(0x12u, 0x34u, 0x56u, 0xFFu);
    else if(colorM == 2u)
        rgba = ColorRGBA_pack(0xFFu, 0x00u, 0x80u, 0x00u);
    else if(colorM == 3u)
        rgba = ColorRGBA_pack(0xFFu, 0xFFu, 0xFFu, 0xFFu);

    if(ColorRGBA_alpha(rgba) > 0xFFu)
        return false;

    ImageArena_reset(arena);
    return true;
}

/**
 * Executes Tier 2 poison-value sweeps across Graphics and ImageMemory.
 * @return true when all poison checks pass
 */
static bool gaEdgeTestPoisonSweeps()
{
    if(Image_asGraphicsConst(nullptr) != nullptr)
        return false;

    if(Image_asBackingConst(nullptr) != nullptr)
        return false;

    ImagePool zeroPool;
    zeroPool.id = 0u;
    zeroPool.pointer = nullptr;
    if(ImageMemory_map(zeroPool, 0u) != nullptr)
        return false;

    if(ImageMemory_contains(zeroPool, 0u, 16u))
        return false;

    Graphics zeroG;
    zeroG.id = 0u;
    zeroG.pointer = nullptr;
    if(Graphics_submit(zeroG))
        return false;

    return true;
}

/**
 * Forks a child under default MEMORY_FAULT_ABORT to verify double-free or
 * FREED sentinel misuse on Graphvex_arena emits FATAL MEMORY FAULT + tip:
 * and dies with SIGABRT.
 * @param useFreedSentinel true to free FREED sentinel, false to double-free block
 * @return true when child terminates with SIGABRT and expected diagnostics
 */
static bool gaEdgeAssertAbortWithTip(bool useFreedSentinel)
{
#if defined(VEX_PLATFORM_WINDOWS_X86_64) || defined(VEX_PLATFORM_WINDOWS_ARM64)
    (discard) useFreedSentinel;
    return true;
#else
    i32 pipeFd[2] = { -1, -1 };
    if(pipe(pipeFd) != 0)
        return false;

    pid_t pid = fork();
    if(pid < 0)
    {
        close(pipeFd[0]);
        close(pipeFd[1]);
        return false;
    }

    if(pid == 0)
    {
        close(pipeFd[0]);
        (discard) dup2(pipeFd[1], STDERR_FILENO);
        close(pipeFd[1]);
        Memory_setFaultPolicy(MEMORY_FAULT_ABORT);

        if(useFreedSentinel)
        {
            (discard) MemoryArena_free(Graphvex_arena(), FREED);
            _exit(0);
        }

        any blk = MemoryArena_alloc(Graphvex_arena(), 0x702u, 64u);
        any keep = MemoryArena_alloc(Graphvex_arena(), 0x702u, 64u);
        (discard) keep;
        (discard) MemoryArena_free(Graphvex_arena(), blk);
        (discard) MemoryArena_free(Graphvex_arena(), blk);
        _exit(0);
    }

    close(pipeFd[1]);

    utf8 dump[4096];
    memset(dump, 0, sizeof(dump));
    bytes total = 0u;

    while(total + 1u < sizeof(dump))
    {
        i64 n = (i64) read(pipeFd[0], dump + total, sizeof(dump) - 1u - total);
        if(n <= 0)
            break;
        total += (bytes) n;
    }

    close(pipeFd[0]);

    i32 status = 0;
    if(waitpid(pid, &status, 0) != pid)
        return false;

    if(!WIFSIGNALED(status) || WTERMSIG(status) != SIGABRT)
        return false;

    return string_contains(dump, "FATAL MEMORY FAULT")
        && string_contains(dump, "double-free")
        && string_contains(dump, "tip:");
#endif
}

/**
 * Executes Tier 4 CVE memory-fault probes on Graphvex_arena.
 * @return true when death tests, UAF checks, and scoped fault policy pass
 */
static bool gaEdgeTestCveProbes()
{
    if(Memory_faultPolicy() != MEMORY_FAULT_ABORT)
        return false;

    if(!gaEdgeAssertAbortWithTip(false) || !gaEdgeAssertAbortWithTip(true))
        return false;

    any blk = MemoryArena_alloc(Graphvex_arena(), 0x703u, 64u);
    any anchor = MemoryArena_alloc(Graphvex_arena(), 0x703u, 64u);
    if(!blk || !anchor)
    {
        (discard) MemoryArena_free(Graphvex_arena(), blk);
        (discard) MemoryArena_free(Graphvex_arena(), anchor);
        return false;
    }

    if(!MemoryArena_free(Graphvex_arena(), blk))
        return false;

    if(!Memory_isFreed(blk))
        return false;

    if(Memory_safeHeader(blk) != nullptr || Memory_type(blk) != 0u || Memory_length(blk) != 0u)
        return false;

    if(Memory_realloc(blk, 128u) != nullptr)
        return false;

    Memory_setFaultPolicy(MEMORY_FAULT_RETURN_FALSE);
    bool dfBlk = MemoryArena_free(Graphvex_arena(), blk);
    bool dfSent = MemoryArena_free(Graphvex_arena(), FREED);
    Memory_setFaultPolicy(MEMORY_FAULT_ABORT);

    if(dfBlk || dfSent || Memory_faultPolicy() != MEMORY_FAULT_ABORT)
        return false;

    if(!MemoryArena_free(Graphvex_arena(), anchor))
        return false;

    return true;
}

/**
 * Runs all 4 exhaustion tiers for vex/graphvex/api.
 * @param seed deterministic PRNG seed for Tier 3 chaos sampling
 * @return true on pass
 */
bool GraphvexApiEdgeExhaust_runAll(u64 seed)
{
    if(!Memory_init(0u))
        return false;

    if(!gaEdgeTestCveProbes())
    {
        fprint(stderr, "GraphvexApiEdgeExhaust: FAIL CVE probes");
        return false;
    }

    ImagePool pool = ImagePool_software(4u * 1024u * 1024u);
    if(!pool.pointer || pool.pointer == FREED)
        return false;

    ImageArena arena = ImageArena(pool, IMAGE_MEMORY_SHARED, 0u);
    Graphics g = Graphics(pool);
    if(!arena.pointer || arena.pointer == FREED || !g.pointer || g.pointer == FREED)
    {
        Graphics_destroy(&g);
        ImageArena_destroy(&arena);
        ImagePool_destroy(&pool);
        return false;
    }

    bool ok = true;

    for(u32 mask = 0u; mask < 32u && ok; mask++)
    {
        u8 a0 = (u8) ((mask >> 0u) & 1u);
        u8 a1 = (u8) ((mask >> 1u) & 1u);
        u8 a2 = (u8) ((mask >> 2u) & 1u);
        u8 a3 = (u8) ((mask >> 3u) & 1u);
        u8 a4 = (u8) ((mask >> 4u) & 1u);
        if(!gaEdgeRunVector(pool, arena, g, a0, a1, a2, a3, a4))
        {
            fprint(stderr, "GraphvexApiEdgeExhaust: FAIL 2^5 mask=", mask);
            ok = false;
        }
    }

    for(u32 i = 0u; i < EDGE_GRAPHVEX_API_PAIRWISE_COUNT && ok; i++)
    {
        GraphvexApiEdgeVector v = g_graphvexApiEdgePairwise[i];
        if(!gaEdgeRunVector(pool, arena, g, v.arenaKindMode, v.imageDimsMode,
                            v.bufferOpMode, v.rectBoundsMode, v.colorValMode))
        {
            fprint(stderr, "GraphvexApiEdgeExhaust: FAIL pairwise idx=", i);
            ok = false;
        }
    }

    if(ok && !gaEdgeTestPoisonSweeps())
    {
        fprint(stderr, "GraphvexApiEdgeExhaust: FAIL poison sweeps");
        ok = false;
    }

    u64 prng = seed;
    for(u32 i = 0u; i < 64u && ok; i++)
    {
        u8 a0 = (u8) (gaEdgeRandU32(&prng) % 5u);
        u8 a1 = (u8) (gaEdgeRandU32(&prng) % 4u);
        u8 a2 = (u8) (gaEdgeRandU32(&prng) % 5u);
        u8 a3 = (u8) (gaEdgeRandU32(&prng) % 5u);
        u8 a4 = (u8) (gaEdgeRandU32(&prng) % 4u);
        if(!gaEdgeRunVector(pool, arena, g, a0, a1, a2, a3, a4))
        {
            fprint(stderr, "GraphvexApiEdgeExhaust: FAIL chaos seed=", seed, " iter=", i);
            ok = false;
        }
    }

    Graphics_destroy(&g);
    ImageArena_destroy(&arena);
    ImagePool_destroy(&pool);

    return ok;
}

#if defined(EDGE_EXHAUST_STANDALONE)
/**
 * Parses --edge-seed <u64> from command line arguments.
 * @param argc argument count
 * @param argv argument vector
 * @return parsed seed or default seed
 */
static u64 gaEdgeParseSeed(i32 argc, utf8 **argv)
{
    u64 seed = 20261126ull;

    for(i32 i = 1; i + 1 < argc; i++)
    {
        if(string_equals(argv[i], "--edge-seed"))
            seed = (u64) strtoull(argv[i + 1], nullptr, 10);
    }

    return seed;
}

/**
 * Standalone entry point for vex/graphvex/api edge exhaustion harness.
 * @param argc argument count
 * @param argv argument vector
 * @return 0 on pass, 1 on failure
 */
i32 main(i32 argc, utf8 **argv)
{
    u64 seed = gaEdgeParseSeed(argc, argv);

    if(!GraphvexApiEdgeExhaust_runAll(seed))
        return 1;

    print("graphvex/api edge_exhaust: PASS (seed=", seed, ")");
    return 0;
}
#endif
