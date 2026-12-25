# Build Phoenix on Windows

Run PowerShell from the repository root with Python 3.14 and Git installed. The build uses Zig 0.14.1 and the Theos iPhoneOS16.5 SDK.

~~~powershell
py -m venv .venv
.venv/Scripts/python -m pip install ziglang==0.14.1
git clone --depth 1 --filter=blob:none --sparse https://github.com/theos/sdks.git .sdks
git -C .sdks sparse-checkout set iPhoneOS16.5.sdk
~~~

Extract the Windows apple-codesign 0.29.0 release under .cache/rc, then run the following commands.

~~~powershell
./build.ps1
py release.py
~~~

The ZIP containing both formats and its checksum are in `dist/release/`. No Minecraft IPA is needed.

## Optional local IPA for device testing

~~~powershell
$game = "C:/Games/Minecraft-1.26.71.ipa"  # Replace with your original IPA
py build_framework_ipa.py "$game"
$patched = "dist/Phoenix-v1-1.26.71-resign-required.ipa"
py check_phoenix_ipa.py "$patched" "$game"
~~~

Use a clean, locally owned arm64 app suitable for re-signing. The builder extracts a working copy under `.cache/`. The resulting IPA still requires device signing. Keep the IPA and game assets private.

## Optional tests and local demo packs

The policy and camera tests use Visual Studio Build Tools. Check the compiler path in `test_policy.cmd` if your installation differs. The demo builder uses the standalone dylib for its local bundle. Install only one copy of Phoenix.

~~~powershell
./test_policy.cmd
./standalone.ps1
py demo_variants.py "$game"
py sky_pack.py "$game"
py test_merged.py "$game"
~~~

## Prepare the GitHub prerelease

Attach only the ZIP and checksum from `dist/release/` to the matching v1 source tag. Use [RELEASE.md](RELEASE.md) for the description. Verify signing, launch, terrain shadows and sky reflections on hardware before claiming device support.
