#include <fstream>
#include <sstream>
#include <iostream>
#include <string>
#include <vector>
#include <cuda_runtime.h>

using namespace std;

bool loadOBJ(const string& filename, vector<float4>& vertexCoords, vector<uint4>& triangleCoords, int objectId, int offset) {
    ifstream file(filename);
    if (!file.is_open()) {
        cerr << "Failed to open OBJ file: " << filename << "\n";
        return false;
    }

    string line;
    while (getline(file, line)) {
        istringstream ss(line);
        string prefix;
        ss >> prefix;

        if (prefix == "v") {
            float4 v;
            ss >> v.x >> v.y >> v.z;
			v.w = objectId;
            vertexCoords.push_back(v);
        } else if (prefix == "f") {
            uint4 tri;
            ss >> tri.x >> tri.y >> tri.z;
            tri.x += offset - 1; 
			tri.y += offset - 1; 
			tri.z += offset - 1; // OBJ indices start at 1
			tri.w = 0;
            triangleCoords.push_back(tri);
        }
    }

    return true;
}