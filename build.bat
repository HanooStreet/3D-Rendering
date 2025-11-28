@echo off

if exist main.exe del "main.exe"

if exist main.exp attrib -h main.exp
if exist main.lib attrib -h main.lib
if exist SDL3.dll attrib -h main.lib


echo.
echo.
echo.
echo.
echo.
echo.
echo.
echo.
echo.
echo.

nvcc main.cu pipeline.cu sdl.cpp modelmaker.cpp blelloch.cu -I"C:\Libraries\SDL3-3.2.18\include" -L"C:\Libraries\SDL3-3.2.18\lib\x64" -Wno-deprecated-gpu-targets --extended-lambda -rdc=true -o main.exe -lSDL3 -Xlinker "\"C:\Program Files (x86)\Windows Kits\10\Lib\10.0.26100.0\um\x64\OpenGL32.Lib"" 2>&1 | findstr /v "tmpxft_ Creating library"

if exist main.exp attrib +h "main.exp" 
if exist main.lib attrib +h "main.lib" 
if exist SDL3.dll attrib +h "SDL3.dll" 

if exist main.exe main.exe