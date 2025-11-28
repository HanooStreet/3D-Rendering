// pipeline.h
#ifndef PIPELINE_H
#define PIPELINE_H

#include <cuda_runtime.h>
#include <SDL3/SDL.h>

void mainLoop(cudaSurfaceObject_t surface, SDL_Window* window, int width, int height);

#endif // PIPELINE_H