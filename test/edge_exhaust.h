#ifndef GRAPHVEX_API_TEST_EDGE_EXHAUST_H
#define GRAPHVEX_API_TEST_EDGE_EXHAUST_H

#include "vex.h"

/**
 * Executes the 4-tier (2 + e)^k combinatorial exhaustion, poison-value,
 * seeded chaos, and CVE memory-fault suite for vex/graphvex/api.
 * @param seed deterministic PRNG seed for Tier 3 chaos sampling
 * @return true when all 4 tiers pass
 */
bool GraphvexApiEdgeExhaust_runAll(u64 seed);

#endif
