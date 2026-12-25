$ErrorActionPreference="Stop"
$zig=".venv/Lib/site-packages/ziglang/zig.exe"
$sdk=(Resolve-Path .sdks/iPhoneOS16.5.sdk).Path
$env:ZIG_GLOBAL_CACHE_DIR="$PWD/.cache/ios36"
$flags=@("cc","-target","aarch64-ios.14.0","-isysroot",$sdk,"-isystem","$sdk/usr/include","-iframework","$sdk/System/Library/Frameworks","-Werror=unguarded-availability","-Werror=unguarded-availability-new","-O2","-fblocks","-c")
$ini=ConvertTo-Json -Compress -InputObject (Get-Content DynamicShadowsIOS/DynamicShadows.ini -Raw)
$metal=ConvertTo-Json -Compress -InputObject (Get-Content DynamicShadowsIOS/Shadow.metal -Raw)
New-Item -ItemType Directory -Force .cache | Out-Null
Set-Content .cache/Embedded.h -Encoding ascii -Value "static NSString *defaults=@$ini;`nstatic NSString *metalText=@$metal;"
& $zig @flags -fobjc-arc -DCB_MERGED -I.cache DynamicShadowsIOS/Shadows.m -o .cache/MergedShadows.o
if ($LASTEXITCODE) {throw "Shadow compile failed"}
foreach ($src in "fishhook.c","Loader.m","Buffers.m") {
    $opts=@(); if ($src.EndsWith(".m")) {$opts+="-fobjc-arc"}
    & $zig @flags @opts $src
    if ($LASTEXITCODE) {throw $src}
}

& $zig build-lib -dynamic -headerpad 1000 -target aarch64-ios.14.0 -O ReleaseSmall "-femit-bin=Phoenix.dylib" -install_name '@executable_path/Frameworks/Phoenix.dylib' -L "$sdk/usr/lib" -F "$sdk/System/Library/Frameworks" -lSystem -lobjc -framework Foundation -framework Metal -framework QuartzCore -framework UIKit -framework CoreGraphics .cache/MergedShadows.o fishhook.o Loader.o Buffers.o
if ($LASTEXITCODE) {throw "Link failed"}
& $zig build-lib -dynamic -headerpad 1000 -target aarch64-ios.14.0 -O ReleaseSmall "-femit-bin=.cache/Phoenix" -install_name '@rpath/Phoenix.framework/Phoenix' -L "$sdk/usr/lib" -F "$sdk/System/Library/Frameworks" -lSystem -lobjc -framework Foundation -framework Metal -framework QuartzCore -framework UIKit -framework CoreGraphics .cache/MergedShadows.o fishhook.o Loader.o Buffers.o
if ($LASTEXITCODE) {throw "Framework link failed"}


