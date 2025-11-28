#include <SDL3/SDL.h>
#include <SDL3/SDL_opengl.h>
#include <cuda_runtime.h>
#include <cuda_gl_interop.h>
#include <thrust/device_vector.h>
#include <thrust/device_ptr.h>
#include <thrust/sort.h>
#include <math.h>
#include <cmath>
#include <cstdio>
#include <cstdint>
#include <string>
#include <vector>
#include <limits>
#include <iostream>
#include "sdl.h"
#include "modelmaker.h"
#include "common.h"
#include "blelloch.h"

#define cudaCheck(err) \
    if ((err) != cudaSuccess) { \
        fprintf(stderr, "CUDA error %d: %s at %s:%d\n", (int)(err), cudaGetErrorString(err), __FILE__, __LINE__); \
        exit(EXIT_FAILURE); \
    }

//defined in blelloch.h
__constant__ unsigned int triangleCountConst; 


__global__ void calcNormals(const float4* __restrict__ vertexCoords, const uint4* __restrict__ triangleIndexes, float3* __restrict__ triangleNormals, unsigned int triangleCount) {
    int idx = blockIdx.x * blockDim.x + threadIdx.x;
    if (idx >= triangleCount) return;

    uint4 tri = triangleIndexes[idx];
    float4 v0 = vertexCoords[tri.x];
    float4 v1 = vertexCoords[tri.y];
    float4 v2 = vertexCoords[tri.z];

    float4 edge1 = subtract(v1, v0);
    float4 edge2 = subtract(v2, v0);

    float3 normal = crossFloat3(edge1, edge2);

    triangleNormals[idx] = normalize(normal);
}

uint3 loadGeometry(float4** vertexCoords, uint4** triangleIndexes, float3** triangleNormals) {
	std::vector<std::string> files = {"lulu.obj"};
	std::vector<float4> CPUvertexCoords;
	std::vector<uint4> CPUtriangleIndexes;
	
	unsigned int vertexCount = 0;
	for (int i = 0; i < files.size(); i++) {
		loadOBJ("lulu.obj", CPUvertexCoords, CPUtriangleIndexes, i, vertexCount); // Todo: the file is literally hard coded, i dont know how i managed to hallucinate this
		vertexCount = CPUvertexCoords.size();
	}
	unsigned int triangleCount = CPUtriangleIndexes.size();
	
	cudaCheck(cudaMalloc(vertexCoords, vertexCount * sizeof(float4)));
	cudaCheck(cudaMalloc(triangleIndexes, triangleCount * sizeof(uint4)));
	cudaCheck(cudaMalloc(triangleNormals, triangleCount * sizeof(float3)));
	
	cudaCheck(cudaMemcpy(*vertexCoords, CPUvertexCoords.data(), vertexCount * sizeof(float4), cudaMemcpyHostToDevice));
    cudaCheck(cudaMemcpy(*triangleIndexes, CPUtriangleIndexes.data(), triangleCount * sizeof(uint4), cudaMemcpyHostToDevice));
	int threadsPerBlock = 256;
	int blocks = (triangleCount + threadsPerBlock - 1) / threadsPerBlock;
	calcNormals<<<blocks, threadsPerBlock>>>(*vertexCoords, *triangleIndexes, *triangleNormals, triangleCount);
	cudaCheck(cudaDeviceSynchronize());
	return make_uint3(vertexCount, triangleCount, files.size());
}







// Todo: replace dot product with manual calculation, removing the numerous multiply by 0 steps

__constant__ float4 cameraViewMatrix[3];
void createCameraViewMatrix(const float4& cameraPos, const float4& cameraVec) {
    float4 forward = normalize(cameraVec);
    float4 worldUp = make_float4(0, 1, 0, 0);
    float4 right = normalize(cross(forward, worldUp));
    float4 up = cross(right, forward);

	float4 viewMat[3];
    viewMat[0] = make_float4(right.x,   right.y,   right.z,   -dot(right, cameraPos));
    viewMat[1] = make_float4(up.x,      up.y,      up.z,      -dot(up, cameraPos));
    viewMat[2] = make_float4(forward.x, forward.y, forward.z, -dot(forward, cameraPos));
    
	cudaMemcpyToSymbol(cameraViewMatrix, viewMat, sizeof(float4) * 3);
}

__constant__ float4 perspectiveMatrix[4];
void createPerspectiveMatrix( float fovYRadians,  float width,  float height,  float nearZ,  float farZ) {
	float aspect = width/height;
    float f = 1.0f / tanf(fovYRadians * 0.5f);
    float zRange = farZ - nearZ;
	
	float4 perspectiveMat[4];
    perspectiveMat[0] = make_float4(f / aspect, 0.0f,   0.0f,						0.0f);
	perspectiveMat[1] = make_float4(0.0f,        f,     0.0f,						0.0f);
	perspectiveMat[2] = make_float4(0.0f,        0.0f,  (farZ) / zRange,   	-(farZ * nearZ) / zRange);
	perspectiveMat[3] = make_float4(0.0f,        0.0f,	1.0f,     					0.0f);

	cudaMemcpyToSymbol(perspectiveMatrix, perspectiveMat, sizeof(float4) * 4);
}

__device__ float3 cameraViewTransform(const float4* __restrict__ vertexCoords, unsigned int vertexCount, float3* __restrict__ vertexCoordsCameraView, int idx) {
	float4 vCoords = __ldg(&vertexCoords[idx]);
	
	float3 vCoordsCameraView = make_float3(dotMatrixVertex(cameraViewMatrix[0], vCoords), dotMatrixVertex(cameraViewMatrix[1], vCoords), dotMatrixVertex(cameraViewMatrix[2], vCoords));
	
	vertexCoordsCameraView[idx] = vCoordsCameraView;
	return vCoordsCameraView;
}

// Vertices directly on the camera will have their z value become -1 i think. when rasterizing ignore those verticies maybe
// vertexCoordsPerspective.z holds the perspective divided z value, while .w holds the z value in camera space
__device__ void perspectiveTransform(const float3 vCoordsCameraView, unsigned int vertexCount, float4* __restrict__ vertexCoordsPerspective, int idx, int width, int height) {
	float w = (vCoordsCameraView.z == 0.0f) ? 1.0f : 1.0f / vCoordsCameraView.z;
	vertexCoordsPerspective[idx] = make_float4((1 + dot(perspectiveMatrix[0], vCoordsCameraView) * w) / 2 * width, (1 - dot(perspectiveMatrix[1], vCoordsCameraView) * w) / 2 * height, dot(perspectiveMatrix[2], vCoordsCameraView) * w, vCoordsCameraView.z);
}
	
__global__ void vertexShader(const float4* __restrict__ vertexCoords, unsigned int vertexCount, float3* __restrict__ vertexCoordsCameraView, float4* __restrict__ vertexCoordsPerspective, int width, int height) {
	int idx = blockIdx.x * blockDim.x + threadIdx.x;
	if (idx >= vertexCount) return;
	
	float3 vCoordsCameraView = cameraViewTransform(vertexCoords, vertexCount, vertexCoordsCameraView, idx);
	perspectiveTransform(vCoordsCameraView, vertexCount, vertexCoordsPerspective, idx, width, height);
}

// For grass, figure out how many floats are in the instance. required: x,y,z,windx,windy(forms a vector),windstrength, grassheight? so 7?
//__global__ void computeShaderPerInstance(int instanceCount, float########* result)








#define geometryShaderThreadsPerBlock 256

__global__ void geometryShader1(const float4* __restrict__ vertexCoordsPerspective, const uint4* __restrict__ triangleIndexes, float4* __restrict__ triangleCoords, 
								int tileWidthLog, int tileHeightLog, int width, int height, uint4* __restrict__ triangleBoundingBoxSize) {
	
	__shared__ unsigned int sharedArray[geometryShaderThreadsPerBlock];
	
	int idThread = threadIdx.x;
	int idx = blockIdx.x * blockDim.x + idThread;
	
	if (idx >= triangleCountConst) {
		sharedArray[threadIdx.x] = 0;
		return;
	}
	
	// Input assembly
	uint4 triangleIndex = __ldg(&triangleIndexes[idx]);
	float4 p1 = __ldg(&vertexCoordsPerspective[triangleIndex.x]);
	float4 p2 = __ldg(&vertexCoordsPerspective[triangleIndex.y]);
	float4 p3 = __ldg(&vertexCoordsPerspective[triangleIndex.z]);
	{
	int idx3 = idx * 3; // Todo: investigate if caching can make it better by not needing to pull coords from global memory on duplicate vertexes
	triangleCoords[idx3    ] = p1;
	triangleCoords[idx3 + 1] = p2;
	triangleCoords[idx3 + 2] = p3;
	}
	
	int maxX = fminf(fmaxf(fmaxf(p1.x, p2.x), p3.x), width-1);
	int maxY = fminf(fmaxf(fmaxf(p1.y, p2.y), p3.y), height-1);
	int minX = fmaxf(fminf(fminf(p1.x, p2.x), p3.x), 0.0f);
	int minY = fmaxf(fminf(fminf(p1.y, p2.y), p3.y), 0.0f);
	
	int tileMaxX = maxX >> tileWidthLog;
	int tileMaxY = maxY >> tileHeightLog;
	int tileMinX = minX >> tileWidthLog;
	int tileMinY = minY >> tileHeightLog;
	
	int tileCount = (tileMaxX - tileMinX + 1) * (tileMaxY - tileMinY + 1);
	sharedArray[idThread] = tileCount;
	
	__syncthreads();
	
	if ((idThread & 3) == 0) {
		triangleBoundingBoxSize[idx >> 2] = make_uint4(tileCount, sharedArray[idThread+1], sharedArray[idThread+2], sharedArray[idThread+3]);
	}
	
	//Assuming 1536 threads are being run per SM, i get 65 bytes (bools) of shared memory per thread
	//Thus in each 8 thread group, 
	
	//for (int x = tileMinX; x <= tileMaxX; x++) {
	//	for (int y = tileMinY; y <= tileMaxY; y++) {
	//		int index = (x + y * gridWidth) * triangleCount + idx;
	//		
	//		localTriangleBitMask
			//triangleTileBitMask[index >> 3] |= (1 << (index & 7)); // Allegedly >>3 divides by 8 and &7 does mod 8
			// Todo: Make threads organize themselves into 8-triangle groups. then they all upload their bool into shared memory, and then one of the threads per triangle-group writes that int to global memory. (Note, multiple triangle groups exist per block)
			// Note2: Will need to redo logic of the rasterizer, as this method requires padding such that each tile has a dedicated amount of ints (ie no 2 tiles will share an int like currently) 
	//		if (idx == 8 && x == 81 && y == 42) printf("index>>3: %d     1<<index&7: %d     triangleBitMask: %d\n", index>>3, (1 << (index & 7)), triangleTileBitMask[index >> 3]);
	//
	//	}
	//}
}



__global__ void geometryShader2(const float4* __restrict__ triangleCoords, int tileWidthLog, int tileHeightLog, int width, int height, 
								const uint4* __restrict__ triangleBoundingBoxSize, uint2* __restrict__ triangleTilePairs) {
	
	__shared__ uint4 startIndex[geometryShaderThreadsPerBlock >> 2];
	
	int idThread = threadIdx.x;
	int idx = blockIdx.x * blockDim.x + threadIdx.x;
	int screenBlocksX = gridDim.x;
	
	if (idx >= triangleCountConst) return;

	if ((idThread & 3) == 0) {
		startIndex[idThread >> 2] = triangleBoundingBoxSize[idx >> 2];
	} 
	
	
	
	
	
	int idx3 = idx * 3; 
	float4 p1 = triangleCoords[idx3    ];
	float4 p2 = triangleCoords[idx3 + 1];
	float4 p3 = triangleCoords[idx3 + 2];
	
	int maxX = fminf(fmaxf(fmaxf(p1.x, p2.x), p3.x), width-1);
	int maxY = fminf(fmaxf(fmaxf(p1.y, p2.y), p3.y), height-1);
	int minX = fmaxf(fminf(fminf(p1.x, p2.x), p3.x), 0.0f);
	int minY = fmaxf(fminf(fminf(p1.y, p2.y), p3.y), 0.0f);
	
	int tileMaxX = maxX >> tileWidthLog;
	int tileMaxY = maxY >> tileHeightLog;
	int tileMinX = minX >> tileWidthLog;
	int tileMinY = minY >> tileHeightLog;
	
	__syncthreads();
	unsigned int offset = 0;
	uint4 groupPull = startIndex[idThread >> 2];
	if ((idThread & 3) == 0) {
		offset = groupPull.x;
	} else if ((idThread & 3) == 1) {
		offset = groupPull.y;
	} else if ((idThread & 3) == 2) {
		offset = groupPull.z;
	} else {
		offset = groupPull.w;
	}
	

	
	int count = 0;
	for (int x = tileMinX; x <= tileMaxX; x++) {
		for (int y = tileMinY; y <= tileMaxY; y++) {
			uint2 pair = make_uint2(idx, x + y * screenBlocksX);
			triangleTilePairs[offset + count] = pair;
			++count;
		}
	}
}






__global__ void computeShader(const uint2* __restrict__ triangleTilePairs, const unsigned int triangleTilePairsCount, unsigned int* __restrict__ tileOffsets) {
	idx = blockIdx.x * (blockDim.x - 1) + threadIdx.x - 1;
	
	extern __shared__ unsigned int tileOffsetsShared[];

	if (idx >= triangleTilePairsCount) return;
	
	tileOffsetsShared[threadIdx.x] = triangleTilePairs[idx];
	__syncthreads();
	
	if (threadIdx.x == 0) return;
	
	if tileOffsetsShared[threadIdx.x] != tileOffsetsShared[threadIdx.x - 1] {
		tileOffsets[tileOffsetsShared[threadIdx.x]] = idx;
	}
}

	




__device__ inline float edge(float4 a, float4 b, float4 p) {
	return (p.x - a.x)*(b.y - a.y) - (p.y - a.y)*(b.x - a.x);
}

__device__ inline float edge(float4 a, float4 b, float2 p) {
	return (p.x - a.x)*(b.y - a.y) - (p.y - a.y)*(b.x - a.x);
}

__device__ void print_uint8_array(const uint8_t arr[], size_t length) {
    for (size_t i = 0; i < length; i++) {
        printf("%u ", arr[i]);
    }
    printf("\n");
}

__device__ void print(const float4 f) {
	printf("float4: %f     %f     %f     %f\n", f.x,f.y,f.z,f.w);
}

__device__ void print(const float3 f) {
	printf("float3: %f     %f     %f\n", f.x,f.y,f.z);
}

__device__ void print(const float2 f) {
	printf("float2: %f     %f\n", f.x,f.y);
}

// Assuming 1536 threads are being run per SM, i get 42 (65536/1536) registers per thread. 
__global__ void fragmentShader(const uint8_t* __restrict__ triangleTileBitMask, unsigned int triangleCount, const float4* __restrict__ triangleCoords, int bytesPerLoop, cudaSurfaceObject_t surface) {
	
__global__ void fragmentShader(const uint2* __restrict__ triangleTilePairs, const unsigned int* __restrict__ tileOffsets, const float4* __restrict__ triangleCoords, int bytesPerLoop, cudaSurfaceObject_t surface) {
	int idx = blockIdx.x * blockDim.x + threadIdx.x;
	int idy = blockIdx.y * blockDim.y + threadIdx.y;
	
	int idThread = threadIdx.x + threadIdx.y * blockDim.x;
	int arrayStartBit = ((blockIdx.x + blockIdx.y * gridDim.x) * triangleCount);
	
	extern __shared__ uint8_t sharedArray[]; // Should be a power of 2, divisible by 32 and also should be not too large that it exceeds 800k bit cap
	__shared__ float4 trianglePoints[3];
	
	
	int countLoop = bytesPerLoop;
	
	float closestDepth = 2.0f;
	float3 closestCoords = make_float3(0.0f, 0.0f, 0.0f);
	
	for (int i = 0; i < triangleCount; i++) {
		
		if (countLoop == bytesPerLoop) {
			countLoop = 0;
			
			if (idThread < bytesPerLoop && i + idThread < triangleCount) {
				sharedArray[idThread] = __ldg(&triangleTileBitMask[(arrayStartBit + i >> 3) + idThread]);
			}
		}
		
		__syncthreads();
		
		
		if (i == 8 && blockIdx.x == 81 && blockIdx.y == 42 && threadIdx.x == 3 && threadIdx.y == 1) {
			printf("indexFromTriangle: %d\n", (arrayStartBit + 0 >> 3) + 1);
			printf("arrayStartBit: %d     countLoop>>3: %d\n", arrayStartBit, countLoop>>3);
			printf("sharedArray[countLoop>>3]: %d     offset: %d\n", sharedArray[countLoop >> 3], ((arrayStartBit + countLoop) & 7));
			printf("sharedArray[1]: %d     %d\n", sharedArray[1], triangleTileBitMask[(arrayStartBit + 0 >> 3) + 1]);
		}
		
		if ((sharedArray[countLoop >> 3] >> ((arrayStartBit + countLoop) & 7)) & 1) { // True if the bit is a 1. All threads will enter this if statement
			
			if (idThread < 3) { // Will be serialized due to memory bank conflict, unavoidable i think?
				trianglePoints[idThread] = __ldg(&triangleCoords[i*3 + idThread]);
			}
			
			__syncthreads();
	
			float4 p0 = trianglePoints[0];
			float4 p1 = trianglePoints[1];
			float4 p2 = trianglePoints[2];
			
			// 18 Registers used so far	
			
			float2 center = make_float2(idx + 0.5f, idy + 0.5f);
			
			float area = 1.0f / edge(p0, p1, p2);
			float3 w = make_float3(edge(p0, p1, center) * area, edge(p2, p0, center) * area, edge(p1, p2, center) * area);
			
			if (i == 8 && blockIdx.x == 81 && blockIdx.y == 42 && threadIdx.x == 3 && threadIdx.y == 1) {
				printf("area: %f     \n", area);
				print(p0);
				print(p1);
				print(p2);
				print(w);
				print(center);
			}
			
			
			
			if ((w.x >= 0 && w.y >= 0 && w.z >= 0) || (w.x <= 0 && w.y <= 0 && w.z <= 0)) {
				

				
				// vertexCoordsPerspective.z holds the perspective divided z value, while .w holds the z value in camera space
				float depth = w.x * p0.z + w.y * p1.z + w.z * p2.z;
				float3 coords = make_float3(  (p0.x * w.x + p1.x * w.y + p2.x * w.z),   (p0.y * w.x + p1.y * w.y + p2.y * w.z),   (p0.w * w.x + p1.w * w.y + p2.w * w.z));

				if (i == 8 && blockIdx.x == 81 && blockIdx.y == 42 && threadIdx.x == 3 && threadIdx.y == 1) printf("depth: %f\n", depth);
				
				if (depth < closestDepth) {
					closestDepth = depth;
					closestCoords = coords;
				}
				
			}
		}
		
		++countLoop;
	}
	
	int color = 255;
	if (closestDepth == 2.0f) {
		color = 0;
	}
	
	//int color = ((closestDepth + 1) * 255) / 2;
	
	//if (color > 255) {
	//	color = 255;
	//}
	
	uchar4 pixel = make_uchar4(color, color, color, 255);
    surf2Dwrite(pixel, surface, idx * sizeof(uchar4), idy);
	
}














//const int width = 1536;
//const int height = 1024;



void mainLoop(cudaSurfaceObject_t surface, SDL_Window* window, int width, int height) {
	
	
	
	
	// Scene geometry setup
	float4* vertexCoords = nullptr;
	uint4* triangleIndexes = nullptr;
	float3* triangleNormals = nullptr;
	uint3 counts = loadGeometry(&vertexCoords, &triangleIndexes, &triangleNormals);
	unsigned int vertexCount = counts.x;
	unsigned int triangleCount = counts.y;
	cudaMemcpyToSymbol(triangleCountConst, &counts.y, sizeof(unsigned int));
	//unsigned int objectCount = counts.z;
	float4 cameraPos = make_float4(-5,0,0,1); // Todo: Move camera data into constant memory
	float4 cameraVec = make_float4(1,0,0,0);
	
	
	

	// Vertex shader setup
	float3* vertexCoordsCameraView = nullptr;
	float4* vertexCoordsPerspective = nullptr;
	cudaCheck(cudaMalloc(&vertexCoordsCameraView, vertexCount * sizeof(float3)));
	cudaCheck(cudaMalloc(&vertexCoordsPerspective, vertexCount * sizeof(float4)));
	createPerspectiveMatrix(1.1f, width, height, 0.1f, 500.0f); //This updates float4 perspectiveMatrix[4] in constant memory
	const int vertexShaderThreadsPerBlock = 256;
	const int vertexShaderBlocks = (vertexCount + vertexShaderThreadsPerBlock - 1) / vertexShaderThreadsPerBlock;
	
	
	
	
	// Geometry shader setup
	float4* triangleCoords = nullptr;
	uint4* triangleBoundingBoxSize = nullptr;
	uint2* triangleTilePairs = nullptr; 
	
	unsigned int triangleTilePairsCount;
	cudaCheck(cudaMalloc(&triangleCoords, triangleCount * 3 * sizeof(float4)));
	
	cudaCheck(cudaMalloc(&triangleBoundingBoxSize, (triangleCount + 5) * sizeof(unsigned int))); // purposely not uint4. the +4 is so blelloch sum has a bit of extra padding. required. extra +1 so last element will be total triangleTile pairs count
	cudaCheck(cudaMemset((char*)triangleBoundingBoxSize + triangleCount * sizeof(unsigned int), 0, 5 * sizeof(unsigned int)));
	
	// I could malloc this every frame, might cause slowdown but will ensure no overflow. Consider if global memory is full (unlikely)
	cudaCheck(cudaMalloc(&triangleTilePairs, triangleCount * sizeof(uint2) * 5000)); // The 5000 is arbitrary, hope triangles on average dont cover more than 5000 tiles; Todo: implement overflow protection
	thrust::device_ptr<uint2> triangleTilePairsThrush = thrust::device_pointer_cast(triangleTilePairs);
	//const int geometryShaderThreadsPerBlock = 256; Declared as a macro 
	const int geometryShaderBlocks = (triangleCount + geometryShaderThreadsPerBlock - 1) / geometryShaderThreadsPerBlock;
	
	
	
	
	// Fragment shader setup
	// 8x8 will cause the rasterizer to suck really bad, as it would need to read from global memory into shared memory for every 64 pixels, although then each pixel is reading less triangles so idk
	const int fragmentShaderTileWidth = 8;
	const int fragmentShaderTileHeight = 8; 
	const int tileWidthLog = std::log2(fragmentShaderTileWidth);
	const int tileHeightLog = std::log2(fragmentShaderTileHeight);
	const int fragmentShaderNumBlocksWidth = (width + fragmentShaderTileWidth - 1) / fragmentShaderTileWidth;
	const int fragmentShaderNumBlocksHeight = (height + fragmentShaderTileHeight - 1) / fragmentShaderTileHeight;
	const int tileCount = fragmentShaderNumBlocksWidth * fragmentShaderNumBlocksHeight;
	dim3 fragmentShaderThreadsPerBlock(fragmentShaderTileWidth, fragmentShaderTileHeight);
	dim3 fragmentShaderBlocks(fragmentShaderNumBlocksWidth, fragmentShaderNumBlocksHeight);
	
	
	
	
	// Blelloch prefix sum setup
	uint4* triangleOffsets = nullptr;
	unsigned int* tileOffsets = nullptr;
	unsigned int* summedTileOffsets = nullptr;
	cudaCheck(cudaMalloc(&triangleOffsets, (triangleCount + 5) * sizeof(unsigned int))); // purposely not uint4. +4 is so blelloch sum has extra padding (trust)
	cudaCheck(cudaMalloc(&tileOffsets, tileCount * sizeof(unsigned int))); // this is also used in the compute shader for the actual screen tiles due to being conveniently same size/data type
	cudaCheck(cudaMalloc(&summedTileOffsets, tileCount * sizeof(unsigned int)));
	#define blellochPrefixSumThreadsPerBlock 512 // THERE IS A DUPLICATE OF THIS IN BLELLOCH.H
	#define blellochPrefixSum2ThreadsPerBlock 1024
	const int blellochPrefixSumBlocks =  (((triangleCount + 1) >> 2) + blellochPrefixSumThreadsPerBlock - 1) / blellochPrefixSumThreadsPerBlock;
	const int blellochPrefixSum3ThreadsPerBlock = 512;
	const int blellochPrefixSum3Blocks = (((triangleCount + 1) >> 2) + blellochPrefixSum3ThreadsPerBlock - 1) / blellochPrefixSum3ThreadsPerBlock;
	
	
	
	
	
	// https://docs.nvidia.com/cuda/cuda-c-programming-guide/#features-and-technical-specifications table 27, rtx4050=[compute capability 8.9]
	const int bytesPerLoop = 512; // 512 bytes = 4096 bits; Reliant on the fact that my computer can only launch 1536 threads per SM. Thus 1532/8/8 = 24 blocks. 24 blocks each with 4096 bits + 48 bits = 4144 bits which is just shy of the max 4166 (800000/24)
	uint8_t* triangleTileBitMask = nullptr;
	const int triangleTileBitMaskSize = (triangleCount * fragmentShaderNumBlocksWidth * fragmentShaderNumBlocksHeight + 7) / 8;
	cudaCheck(cudaMalloc(&triangleTileBitMask, triangleTileBitMaskSize));
	
	
	
	

	//bool running = true;
    //while (running) {
		
		
		createCameraViewMatrix(cameraPos, cameraVec); //This updates float4 cameraViewMatrix[3] in constant memory
		vertexShader<<<vertexShaderBlocks, vertexShaderThreadsPerBlock>>>(vertexCoords, vertexCount, vertexCoordsCameraView, vertexCoordsPerspective, width, height);
		cudaCheck(cudaDeviceSynchronize());
		
		cudaMemset(triangleTileBitMask, 0, triangleTileBitMaskSize);
		geometryShader1<<<geometryShaderBlocks, geometryShaderThreadsPerBlock>>>(vertexCoordsPerspective, triangleIndexes, triangleCoords, tileWidthLog, tileHeightLog, width, height, triangleBoundingBoxSize);
		cudaCheck(cudaDeviceSynchronize());
	
		blellochPrefixSum<<<blellochPrefixSumBlocks, blellochPrefixSumThreadsPerBlock>>>(triangleBoundingBoxSize, triangleOffsets, tileOffsets);
		cudaCheck(cudaDeviceSynchronize());
		blellochPrefixSum2<<<1, blellochPrefixSum2ThreadsPerBlock>>>(tileOffsets, summedTileOffsets, tileCount);
		cudaCheck(cudaDeviceSynchronize());
		blellochPrefixSum3<<<blellochPrefixSum3Blocks, blellochPrefixSum3ThreadsPerBlock>>>(triangleBoundingBoxSize, triangleOffsets, summedTileOffsets) ;
		cudaCheck(cudaDeviceSynchronize());
		
		geometryShader2<<<geometryShaderBlocks, geometryShaderThreadsPerBlock>>>(triangleCoords, tileWidthLog, tileHeightLog, width, height, triangleBoundingBoxSize, triangleTilePairs);
		cudaCheck(cudaDeviceSynchronize());
		
		
		
		
		
		
		
		
		
		cudaMemcpy(&triangleTilePairsCount, &triangleBoundingBoxSize[triangleCount >> 2].w, sizeof(unsigned int), cudaMemcpyDeviceToHost);
		cudaCheck(cudaDeviceSynchronize());
		thrust::sort(thrust::device, triangleTilePairsThrush, triangleTilePairsThrush + triangleTilePairsCount, [] __device__ (const uint2& a, const uint2& b) { return a.y < b.y; });
		cudaCheck(cudaDeviceSynchronize());
		
		
		int computeShaderBlocks = (triangleTilePairsCount + 255) >> 8;
		int computeShaderThreadsPerBlock = 256;
		computeShader<<<computeShaderBlocks, computeShaderThreadsPerBlock, computeShaderThreadsPerBlock>>>(triangleTilePairs, triangleTilePairsCount, tileOffsets);
		
		
		//fragmentShader<<<fragmentShaderBlocks, fragmentShaderThreadsPerBlock, bytesPerLoop>>>(triangleTileBitMask, triangleCount, triangleCoords, bytesPerLoop, surface);
		//cudaCheck(cudaDeviceSynchronize());
		
		
		//print(triangleBoundingBoxSize, 4);
		
		
		printf("\n triangleTilePairs \n");
		print(triangleTilePairs, triangleTilePairsCount);
		cudaCheck(cudaDeviceSynchronize());
	
		glDrawArrays(GL_QUADS, 0, 4);
        SDL_GL_SwapWindow(window);
		
	bool running = true;
    while (running) {
		running = checkQuit();
    }
}







