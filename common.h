#pragma once
#include <cuda_runtime.h>
#include <cstdio>
#include <cmath>
#include <string>

inline __host__ __device__ float4 subtract(const float4& a, const float4& b) {
    return make_float4(a.x - b.x, a.y - b.y, a.z - b.z, 0.0f);
}

inline __host__ __device__ float4 cross(const float4& a, const float4& b) {
    return make_float4(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x,
        0.0f
    );
}

inline __host__ __device__ float3 crossFloat3(const float4& a, const float4& b) {
    return make_float3(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    );
}

inline __host__ __device__ float4 normalize(const float4& v) {
    float len = sqrtf(v.x * v.x + v.y * v.y + v.z * v.z);
    return make_float4(v.x / len, v.y / len, v.z / len, 0.0f);
}

inline __host__ __device__ float3 normalize(const float3& v) {
    float len = sqrtf(v.x * v.x + v.y * v.y + v.z * v.z);
    return make_float3(v.x / len, v.y / len, v.z / len);
}

inline __host__ __device__ float dot(const float4& a, const float4& b) {
    return a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
}

inline __host__ __device__ float dot(const float4& a, const float3& b) {
    return a.x * b.x + a.y * b.y + a.z * b.z + a.w;
}

inline __host__ __device__ float dot(const float3& a, const float4& b) {
    return a.x * b.x + a.y * b.y + a.z * b.z + b.w;
}

inline __host__ __device__ float dot(const float3& a, const float3& b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

inline __host__ __device__ float dotMatrixVertex(const float4& a, const float4& b) {
    return a.x * b.x + a.y * b.y + a.z * b.z + a.w;
}

__global__ void printArray(const float4* d_array, int count) {
    if (threadIdx.x == 0 && blockIdx.x == 0) {
        for (int i = 0; i < count; i++) {
            float4 val = d_array[i];
            printf("Index %d: (%f, %f, %f, %f)\n", i, val.x, val.y, val.z, val.w);
        }
        printf("\n");
    }
}

__global__ void printArray(const float3* d_array, int count) {
    if (threadIdx.x == 0 && blockIdx.x == 0) {
        for (int i = 0; i < count; i++) {
            float3 val = d_array[i];
            printf("Index %d: (%f, %f, %f)\n", i, val.x, val.y, val.z);
        }
        printf("\n");
    }
}

__global__ void printArray(const uint4* d_array, int count) {
    if (threadIdx.x == 0 && blockIdx.x == 0) {
        for (int i = 0; i < count; i++) {
            uint4 val = d_array[i];
            printf("Index %d: (%u, %u, %u, %u)\n", i, val.x, val.y, val.z, val.w);
        }
        printf("\n");
    }
}

__global__ void printArray(const uint2* d_array, int count) {
    if (threadIdx.x == 0 && blockIdx.x == 0) {
        for (int i = 0; i < count; i++) {
            uint2 val = d_array[i];
            printf("Index %d: (%u, %u)\n", i, val.x, val.y);
        }
        printf("\n");
    }
}

__device__ void printArray(const unsigned int* d_array, int count) {
    if (threadIdx.x == 0 && blockIdx.x == 0) {
        for (int i = 0; i < count; i++) {
            unsigned int val = d_array[i];
            printf("Index %d: (%u)\n", i, val);
        }
        printf("\n");
    }
}

template <typename T>
inline void print(T d_array, int count) {
    printArray<<<1,1>>>(d_array, count);
    cudaDeviceSynchronize();
}

template <typename T>
inline void print(T d_array, int count, const std::string& prefix) {
    printf("%s", prefix.c_str());
    printArray<<<1,1>>>(d_array, count);
    cudaDeviceSynchronize();
}