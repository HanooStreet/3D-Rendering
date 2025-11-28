#include <SDL3/SDL.h>
#include <SDL3/SDL_opengl.h>
#include <cuda_runtime.h>
#include <cuda_gl_interop.h>
#include <cstdio>
#include <cstdint>
#include "pipeline.h"

const int width = 1536;
const int height = 1024;

// CUDA error checking macro
#define cudaCheck(err) \
    if ((err) != cudaSuccess) { \
        fprintf(stderr, "CUDA error: %s at %s:%d\n", cudaGetErrorString(err), __FILE__, __LINE__); \
        exit(EXIT_FAILURE); \
    }

// Your helper function that creates GL texture, registers with CUDA, maps, and returns surface
cudaSurfaceObject_t createCudaInteropSurface(int width, int height, GLuint* outTexture, cudaGraphicsResource** outCudaResource) {
    GLuint tex = 0;
    glGenTextures(1, &tex);
    glBindTexture(GL_TEXTURE_2D, tex);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, width, height, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
    glBindTexture(GL_TEXTURE_2D, 0);

    cudaGraphicsResource* cudaRes = nullptr;
    cudaError_t err = cudaGraphicsGLRegisterImage(&cudaRes, tex, GL_TEXTURE_2D, cudaGraphicsRegisterFlagsWriteDiscard);
    if (err != cudaSuccess) {
        fprintf(stderr, "cudaGraphicsGLRegisterImage failed: %s\n", cudaGetErrorString(err));
        glDeleteTextures(1, &tex);
        return 0;
    }

    err = cudaGraphicsMapResources(1, &cudaRes);
    if (err != cudaSuccess) {
        fprintf(stderr, "cudaGraphicsMapResources failed: %s\n", cudaGetErrorString(err));
        cudaGraphicsUnregisterResource(cudaRes);
        glDeleteTextures(1, &tex);
        return 0;
    }

    cudaArray_t array;
    err = cudaGraphicsSubResourceGetMappedArray(&array, cudaRes, 0, 0);
    if (err != cudaSuccess) {
        fprintf(stderr, "cudaGraphicsSubResourceGetMappedArray failed: %s\n", cudaGetErrorString(err));
        cudaGraphicsUnmapResources(1, &cudaRes);
        cudaGraphicsUnregisterResource(cudaRes);
        glDeleteTextures(1, &tex);
        return 0;
    }

    cudaResourceDesc resDesc = {};
    resDesc.resType = cudaResourceTypeArray;
    resDesc.res.array.array = array;

    cudaSurfaceObject_t surface = 0;
    err = cudaCreateSurfaceObject(&surface, &resDesc);
    if (err != cudaSuccess) {
        fprintf(stderr, "cudaCreateSurfaceObject failed: %s\n", cudaGetErrorString(err));
        cudaGraphicsUnmapResources(1, &cudaRes);
        cudaGraphicsUnregisterResource(cudaRes);
        glDeleteTextures(1, &tex);
        return 0;
    }

    if (outTexture) *outTexture = tex;
    if (outCudaResource) *outCudaResource = cudaRes;

    return surface;
}

void createCudaInteropSurfaceErrorCheck(cudaSurfaceObject_t surface, SDL_Window* window, SDL_GLContext glctx) {
	if (surface == 0) {
        fprintf(stderr, "Failed to create CUDA-OpenGL interop surface\n");
        SDL_GL_DestroyContext(glctx);
        SDL_DestroyWindow(window);
        SDL_Quit();
        return exit(EXIT_FAILURE);
    }
}

SDL_Window* SDLandGLsetup(SDL_GLContext* glctx) {
	if (!SDL_Init(SDL_INIT_VIDEO)) {
        fprintf(stderr, "SDL_Init failed: %s\n", SDL_GetError());
        exit(EXIT_FAILURE);
    }

    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 3);
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 3);
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_COMPATIBILITY);

    SDL_Window* window = SDL_CreateWindow("I Love Lulu", width, height, SDL_WINDOW_OPENGL);
    if (!window) {
        fprintf(stderr, "SDL_CreateWindow failed: %s\n", SDL_GetError());
        SDL_Quit();
        exit(EXIT_FAILURE);
    }

    *glctx = SDL_GL_CreateContext(window);
    if (!glctx) {
        fprintf(stderr, "SDL_GL_CreateContext failed: %s\n", SDL_GetError());
        SDL_DestroyWindow(window);
        SDL_Quit();
        exit(EXIT_FAILURE);
    }

    SDL_GL_MakeCurrent(window, *glctx);

    glClearColor(0, 0, 0, 1);
	
	return window;
}

void openGLsetup(GLuint texture) {
	static const GLfloat vertices[] = {
        -1.f, -1.f,
         1.f, -1.f,
         1.f,  1.f,
        -1.f,  1.f
    };

    static const GLfloat texCoords[] = {
        0.f, 0.f,
        1.f, 0.f,
        1.f, 1.f,
        0.f, 1.f
    };

	glEnable(GL_TEXTURE_2D); // Can swap to modern version without relying on cpu quad coordinates, neglible increase
	glBindTexture(GL_TEXTURE_2D, texture);  // Maybe bind the CUDA texture inside while loop, might get unbinded somehow idk

	glEnableClientState(GL_VERTEX_ARRAY);
    glEnableClientState(GL_TEXTURE_COORD_ARRAY);
	
	glVertexPointer(2, GL_FLOAT, 0, vertices);
    glTexCoordPointer(2, GL_FLOAT, 0, texCoords);
}

void memoryCleanup(cudaSurfaceObject_t surface, cudaGraphicsResource* cudaTex, GLuint texture, SDL_GLContext glctx, SDL_Window* window) {
	glDisableClientState(GL_VERTEX_ARRAY);
    glDisableClientState(GL_TEXTURE_COORD_ARRAY);
    cudaDestroySurfaceObject(surface);
    cudaGraphicsUnmapResources(1, &cudaTex);
    cudaGraphicsUnregisterResource(cudaTex);
    glDeleteTextures(1, &texture);
    SDL_GL_DestroyContext(glctx);
    SDL_DestroyWindow(window);
    SDL_Quit();
}

int main(int argc, char** argv) {
    
	SDL_GLContext glctx;
	SDL_Window* window = SDLandGLsetup(&glctx);

    cudaGraphicsResource* cudaTex = nullptr;
    GLuint texture = 0;
    cudaSurfaceObject_t surface = createCudaInteropSurface(width, height, &texture, &cudaTex);
    createCudaInteropSurfaceErrorCheck(surface, window, glctx);

	openGLsetup(texture);

	mainLoop(surface, window, width, height);

	memoryCleanup(surface, cudaTex, texture, glctx, window);
    return 0;
}
