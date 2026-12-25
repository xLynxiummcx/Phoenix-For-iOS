$ErrorActionPreference="Stop"
Push-Location $PSScriptRoot
try {
    $zig="../.venv/Lib/site-packages/ziglang/zig.exe"
    $sdk=(Resolve-Path ../.sdks/iPhoneOS16.5.sdk).Path
    $env:ZIG_GLOBAL_CACHE_DIR=(Resolve-Path ../.cache).Path+"/ios36"
    New-Item -ItemType Directory -Force dist | Out-Null
    $ini=ConvertTo-Json -Compress -InputObject (Get-Content DynamicShadows.ini -Raw)
    $metal=ConvertTo-Json -Compress -InputObject (Get-Content Shadow.metal -Raw)
    Set-Content dist/Embedded.h -Encoding ascii -Value "static NSString *defaults=@$ini;`nstatic NSString *metalText=@$metal;"
    & $zig cc -target aarch64-ios.14.0 -isysroot $sdk -isystem "$sdk/usr/include" -F "$sdk/System/Library/Frameworks" -Idist -O2 -fblocks -fobjc-arc -c Shadows.m
    if ($LASTEXITCODE) {throw "Compile failed"}
    & $zig build-lib -dynamic -headerpad 1000 -target aarch64-ios.14.0 -O ReleaseSmall "-femit-bin=dist/DynamicShadows.dylib" -install_name '@executable_path/Frameworks/DynamicShadows.dylib' -L "$sdk/usr/lib" -F "$sdk/System/Library/Frameworks" -lSystem -lobjc -framework Foundation -framework Metal -framework CoreGraphics -framework UIKit -framework QuartzCore Shadows.o
    if ($LASTEXITCODE) {throw "Link failed"}
    $rc=(Get-ChildItem ../.cache/rc -Recurse -Filter rcodesign.exe | Select-Object -First 1).FullName
    & $rc sign --binary-identifier com.dynamicshadows.ios dist/DynamicShadows.dylib
    if ($LASTEXITCODE) {throw "Sign failed"}
    Copy-Item DynamicShadows.ini dist/
} finally { Pop-Location }
