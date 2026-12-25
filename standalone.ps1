$ErrorActionPreference = "Stop"
& ./build.ps1
$rc=(Get-ChildItem .cache/rc -Recurse -Filter rcodesign.exe | Select-Object -First 1).FullName
New-Item -ItemType Directory -Force dist | Out-Null
Copy-Item Phoenix.dylib dist/Phoenix.dylib
& $rc sign --binary-identifier com.phoenix.ios dist/Phoenix.dylib
if ($LASTEXITCODE) { throw "Signature failed" }
py test_dylib.py
if ($LASTEXITCODE) { throw "Standalone dylib checks failed" }

py test_flip.py
if ($LASTEXITCODE) { throw "Capture checks failed" }

Copy-Item CustomBuffers11.ini dist/CustomBuffers11.ini

py test_sky.py
if ($LASTEXITCODE) { throw "Sky face checks failed" }

Copy-Item DynamicShadowsIOS/DynamicShadows.ini dist/DynamicShadows.ini
py DynamicShadowsIOS/verify.py --merged
if ($LASTEXITCODE) { throw "Merged shadow checks failed" }
