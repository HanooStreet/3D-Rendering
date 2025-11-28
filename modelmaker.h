// modelmaker.h
#ifndef MODELMAKER_H
#define MODELMAKER_H

#include <string>
#include <vector>
#include <cuda_runtime.h>

bool loadOBJ(const std::string& filename, std::vector<float4>& vertexCoords, std::vector<uint4>& triangleCoords, int objectId, int offset);

#endif // MODELMAKER_H