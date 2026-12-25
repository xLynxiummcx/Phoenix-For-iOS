@echo off
call "C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\VC\Auxiliary\Build\vcvars64.bat" >nul
cl /nologo /std:c11 /D_CRT_SECURE_NO_WARNINGS test_policy.c /Fo.cache\test_policy.obj /Fe.cache\policy.exe && .cache\policy.exe
if errorlevel 1 exit /b 1
cl /nologo /std:c11 test_camera.c /Fo.cache\test_camera.obj /Fe.cache\camera.exe && .cache\camera.exe
