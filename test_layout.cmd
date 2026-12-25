@echo off
call "C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\VC\Auxiliary\Build\vcvars64.bat" >nul
cl /nologo /std:c11 /LD test_layout.c /Fo.cache/test_layout.obj /Fe.cache/test_layout.dll
if errorlevel 1 exit /b 1
py test_layout.py %*
