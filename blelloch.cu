#include "blelloch.h"

__global__ void blellochPrefixSum(
    const uint4* __restrict__ triangleBoundingBoxSize,
    uint4* __restrict__ triangleOffsets,
    unsigned int* __restrict__ tileOffsets)
{
    __shared__ unsigned int sharedTriangleBoundingBoxSize[
        branchConflictOffset((blellochPrefixSumThreadsPerBlock << 1)) - 1];

    int threadId = threadIdx.x;
    int idx = blockIdx.x * blockDim.x + threadId;
    unsigned int offset = 1;

    if (idx >= ((triangleCountConst + 7 + 1) >> 3)) {
        sharedTriangleBoundingBoxSize[branchConflictOffset((threadId << 1))] = 0;
        sharedTriangleBoundingBoxSize[branchConflictOffset((threadId << 1) + 1)] = 0;
        return;
    }

    unsigned int a, ab, abc;
    unsigned int e, ef, efg, last;

    {
        uint4 triGroup1 = __ldg(&triangleBoundingBoxSize[(idx << 1)]);
        uint4 triGroup2 = __ldg(&triangleBoundingBoxSize[(idx << 1) + 1]);

        a = triGroup1.x;
        ab = a + triGroup1.y;
        abc = ab + triGroup1.z;
        sharedTriangleBoundingBoxSize[branchConflictOffset((threadId << 1))] = abc + triGroup1.w;

        e = triGroup2.x;
        ef = e + triGroup2.y;
        efg = ef + triGroup2.z;
        sharedTriangleBoundingBoxSize[branchConflictOffset((threadId << 1) + 1)] = efg + triGroup2.w;

        last = triGroup2.z;
    }

    // Upsweep
    #pragma unroll
    for (int d = blellochPrefixSumThreadsPerBlock; d > 0; d >>= 1) {
        __syncthreads();
        if (threadId < d) {
            int ai = offset * ((threadId << 1) + 1) - 1;
            int bi = offset * ((threadId << 1) + 2) - 1;
            sharedTriangleBoundingBoxSize[branchConflictOffset(bi)] +=
                sharedTriangleBoundingBoxSize[branchConflictOffset(ai)];
        }
        offset <<= 1;
    }

    __syncthreads();
    if (threadId == 0)
        sharedTriangleBoundingBoxSize[branchConflictOffset((blellochPrefixSumThreadsPerBlock << 1) - 1)] = 0;

    // Downsweep
    #pragma unroll
    for (int d = 1; d <= blellochPrefixSumThreadsPerBlock; d <<= 1) {
        offset >>= 1;
        __syncthreads();
        if (threadId < d) {
            unsigned int ai = offset * ((threadId << 1) + 1) - 1;
            unsigned int bi = offset * ((threadId << 1) + 2) - 1;
            unsigned int t = sharedTriangleBoundingBoxSize[branchConflictOffset(ai)];

            sharedTriangleBoundingBoxSize[branchConflictOffset(ai)] =
                sharedTriangleBoundingBoxSize[branchConflictOffset(bi)];
            sharedTriangleBoundingBoxSize[branchConflictOffset(bi)] += t;
        }
    }

    unsigned int triGroup1Offset = sharedTriangleBoundingBoxSize[branchConflictOffset((threadId << 1))];
    triangleOffsets[(idx << 1)] = make_uint4(
        triGroup1Offset, a + triGroup1Offset, ab + triGroup1Offset, abc + triGroup1Offset);

    unsigned int triGroup2Offset = sharedTriangleBoundingBoxSize[branchConflictOffset((threadId << 1) + 1)];
    triangleOffsets[(idx << 1) + 1] = make_uint4(
        triGroup2Offset, e + triGroup2Offset, ef + triGroup2Offset, efg + triGroup2Offset);

    if (threadId == blellochPrefixSumThreadsPerBlock - 1) {
        tileOffsets[blockIdx.x] =
            last + sharedTriangleBoundingBoxSize[branchConflictOffset((blellochPrefixSumThreadsPerBlock << 1) - 1)];
    }
}

__global__ void blellochPrefixSum2(
    const unsigned int* __restrict__ tileOffsets,
    unsigned int* __restrict__ summedTileOffsets,
    int tileCount)
{
    __shared__ unsigned int sharedTileOffsets[
        branchConflictOffset(blellochPrefixSum2ThreadsPerBlock) - 1];

    int threadId = threadIdx.x;
    unsigned int offset = 1;

    if (threadId >= tileCount) {
        sharedTileOffsets[branchConflictOffset(threadId)] = 0;
        return;
    }

    sharedTileOffsets[branchConflictOffset(threadId)] = tileOffsets[threadId];

    // Upsweep
    #pragma unroll
    for (int d = (blellochPrefixSum2ThreadsPerBlock >> 1); d > 0; d >>= 1) {
        __syncthreads();
        if (threadId < d) {
            int ai = offset * ((threadId << 1) + 1) - 1;
            int bi = offset * ((threadId << 1) + 2) - 1;
            sharedTileOffsets[branchConflictOffset(bi)] += sharedTileOffsets[branchConflictOffset(ai)];
        }
        offset <<= 1;
    }

    __syncthreads();
    if (threadId == 0)
        sharedTileOffsets[branchConflictOffset(blellochPrefixSum2ThreadsPerBlock - 1)] = 0;

    // Downsweep
    #pragma unroll
    for (int d = 1; d < blellochPrefixSum2ThreadsPerBlock; d <<= 1) {
        offset >>= 1;
        __syncthreads();
        if (threadId < d) {
            unsigned int ai = offset * ((threadId << 1) + 1) - 1;
            unsigned int bi = offset * ((threadId << 1) + 2) - 1;
            unsigned int t = sharedTileOffsets[branchConflictOffset(ai)];

            sharedTileOffsets[branchConflictOffset(ai)] = sharedTileOffsets[branchConflictOffset(bi)];
            sharedTileOffsets[branchConflictOffset(bi)] += t;
        }
    }

    summedTileOffsets[threadId] = sharedTileOffsets[branchConflictOffset(threadId)];
}

__global__ void blellochPrefixSum3(
    uint4* __restrict__ triangleBoundingBoxSize,
    const uint4* __restrict__ triangleOffsets,
    unsigned int* __restrict__ summedTileOffsets)
{
    __shared__ unsigned int summedTileOffsetsValue;

    int threadId = threadIdx.x;
    int idx = blockIdx.x * blockDim.x + threadId;

    if (idx >= ((triangleCountConst + 3 + 1) >> 2)) return;

    if (threadId == 0)
        summedTileOffsetsValue = summedTileOffsets[idx >> blellochPrefixSumInt4PerBlockLog];

    __syncthreads();

    uint4 offsets = triangleOffsets[idx];
    unsigned int tileOffset = summedTileOffsetsValue;

    triangleBoundingBoxSize[idx] = make_uint4(
        offsets.x + tileOffset,
        offsets.y + tileOffset,
        offsets.z + tileOffset,
        offsets.w + tileOffset);
}








__global__ void blellochPrefixSum4(
    const uint4* __restrict__ triangleBoundingBoxSize,
    uint4* __restrict__ triangleOffsets,
    unsigned int* __restrict__ tileOffsets)
{
    __shared__ unsigned int sharedTriangleBoundingBoxSize[
        branchConflictOffset((blellochPrefixSumThreadsPerBlock << 1)) - 1];

    int threadId = threadIdx.x;
    int idx = blockIdx.x * blockDim.x + threadId;
    unsigned int offset = 1;

    if (idx > (triangleCountConst >> 3)) {
        sharedTriangleBoundingBoxSize[branchConflictOffset((threadId << 1))] = 0;
        sharedTriangleBoundingBoxSize[branchConflictOffset((threadId << 1) + 1)] = 0;
        return; // https://forums.developer.nvidia.com/t/early-return-and-syncthreads-function/292805     Allegedly having a return before __syncthreads will cause deadlock, however it seems to work in practice so i will ignore this issue !!!
    }

    unsigned int a, ab, abc;
    unsigned int e, ef, efg, last;

    {
        uint4 triGroup1 = __ldg(&triangleBoundingBoxSize[(idx << 1)]);
        uint4 triGroup2 = __ldg(&triangleBoundingBoxSize[(idx << 1) + 1]);

        a = triGroup1.x;
        ab = a + triGroup1.y;
        abc = ab + triGroup1.z;
        sharedTriangleBoundingBoxSize[branchConflictOffset((threadId << 1))] = abc + triGroup1.w;

        e = triGroup2.x;
        ef = e + triGroup2.y;
        efg = ef + triGroup2.z;
        sharedTriangleBoundingBoxSize[branchConflictOffset((threadId << 1) + 1)] = efg + triGroup2.w;

        last = triGroup2.z;
    }

    // Upsweep
    #pragma unroll
    for (int d = blellochPrefixSumThreadsPerBlock; d > 0; d >>= 1) {
        __syncthreads();
        if (threadId < d) {
            int ai = offset * ((threadId << 1) + 1) - 1;
            int bi = offset * ((threadId << 1) + 2) - 1;
            sharedTriangleBoundingBoxSize[branchConflictOffset(bi)] +=
                sharedTriangleBoundingBoxSize[branchConflictOffset(ai)];
        }
        offset <<= 1;
    }

    __syncthreads();
    if (threadId == 0)
        sharedTriangleBoundingBoxSize[branchConflictOffset((blellochPrefixSumThreadsPerBlock << 1) - 1)] = 0;

    // Downsweep
    #pragma unroll
    for (int d = 1; d <= blellochPrefixSumThreadsPerBlock; d <<= 1) {
        offset >>= 1;
        __syncthreads();
        if (threadId < d) {
            unsigned int ai = offset * ((threadId << 1) + 1) - 1;
            unsigned int bi = offset * ((threadId << 1) + 2) - 1;
            unsigned int t = sharedTriangleBoundingBoxSize[branchConflictOffset(ai)];

            sharedTriangleBoundingBoxSize[branchConflictOffset(ai)] =
                sharedTriangleBoundingBoxSize[branchConflictOffset(bi)];
            sharedTriangleBoundingBoxSize[branchConflictOffset(bi)] += t;
        }
    }

    unsigned int triGroup1Offset = sharedTriangleBoundingBoxSize[branchConflictOffset((threadId << 1))];
    triangleOffsets[(idx << 1)] = make_uint4(
        triGroup1Offset, a + triGroup1Offset, ab + triGroup1Offset, abc + triGroup1Offset);

    unsigned int triGroup2Offset = sharedTriangleBoundingBoxSize[branchConflictOffset((threadId << 1) + 1)];
    triangleOffsets[(idx << 1) + 1] = make_uint4(
        triGroup2Offset, e + triGroup2Offset, ef + triGroup2Offset, efg + triGroup2Offset);

    if (threadId == blellochPrefixSumThreadsPerBlock - 1) {
        tileOffsets[blockIdx.x] =
            last + sharedTriangleBoundingBoxSize[branchConflictOffset((blellochPrefixSumThreadsPerBlock << 1) - 1)];
    }
}