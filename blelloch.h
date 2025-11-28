#pragma once
#include <cuda_runtime.h>

// Thread/block constants
#define blellochPrefixSumInt4PerBlockLog 10
#define blellochPrefixSumThreadsPerBlock 512
#define blellochPrefixSum2ThreadsPerBlock 1024

#define NUM_BANKS 32
#define LOG_NUM_BANKS 5
#define branchConflictOffset(n) (n + ((n) >> LOG_NUM_BANKS) + ((n) >> (LOG_NUM_BANKS << 1)))

extern __constant__ unsigned int triangleCountConst;

// Kernel declarations
__global__ void blellochPrefixSum(
    const uint4* __restrict__ triangleBoundingBoxSize,
    uint4* __restrict__ triangleOffsets,
    unsigned int* __restrict__ tileOffsets);

__global__ void blellochPrefixSum2(
    const unsigned int* __restrict__ tileOffsets,
    unsigned int* __restrict__ summedTileOffsets,
    int tileCount);

__global__ void blellochPrefixSum3(
    uint4* __restrict__ triangleBoundingBoxSize,
    const uint4* __restrict__ triangleOffsets,
    unsigned int* __restrict__ summedTileOffsets);
