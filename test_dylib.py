from finish_ipa import check_code
from package_ios import commands, u32, INSTALL, Path, hashlib

import sys
b=Path(sys.argv[1] if len(sys.argv)>1 else 'dist/Phoenix.dylib').read_bytes()
cmds=list(commands(b))
assert b'Phoenix | CustomBuffers' in b and b'com.phoenix.ios' in b
assert u32(b,12)==6
assert any(tag==13 and c[24:].rstrip(b'\0')==INSTALL for tag,c in cmds)
assert any(tag==50 and u32(c,8)==2 and u32(c,12)==14<<16 for tag,c in cmds)
for t,c in cmds:
    if t==12: assert c[24:].startswith((b'/usr/lib/',b'/System/Library/Frameworks/'))
for marker in (b'__mod_init_func',b'CustomBuffers.log',b'v3.7',b'CB_SkyFace',b'SkyCubeResolution',b'generateMipmapsForTexture:',b's_SkyCubeSampler',b'CustomBuffers11.ini',b'FlipY=1',b'ScreenBuffer',b'SceneDepthBuffer',b'SkyCube',b'NearFar',b'NearPlane',b'FarPlane',b'cbFlip',b'setViewport:',b'setViewports:count:',b'global_resource_packs.json',b'Scene capture'):
    assert marker in b,marker
print('arm64 iOS 14, verified signed pages:',check_code(b))
print('SHA256',hashlib.sha256(b).hexdigest())

assert b'cbSeconds' not in b and b'heightH>' not in b

# Shadow projection uses the same Y scale. Reject the legacy NXH rewrite specifically.
assert b'NXH' not in b and b'.w)) * float2(0.5,-0.5);' not in b
assert b'DynamicShadows.dylib' not in b
assert b'Shared Metal hooks' in b and b'DSEncoder' in b and b'CBEncoder' in b
if b'Phoenix compatibility OS=' in b:
    assert b'dsProbe()' not in b
    for marker in (b'Tracking Metal library',b'Metal unavailable',b'Shadow map reduced',
                   b'GPU command completed',b'Metal startup failed'):
        assert marker in b,marker
# One 64-bit initializer for the shared loader.
sections=[c[i:i+80] for t,c in cmds if t==0x19 for i in range(72,len(c),80)]
assert [int.from_bytes(x[40:48],'little') for x in sections if x[:16].rstrip(b'\0')==b'__mod_init_func']==[8]
if b'Phoenix startup 4' in b:
    assert [u32(x,40) for x in sections if x[:16]==b'__objc_nlclslist']==[8]
    for marker in (b'PhoenixLaunchObserver', b'Phoenix main queue active',
                   b'Vanilla startup', b'UIWindowDidBecomeKeyNotification',
                   b'UIApplicationDidBecomeActiveNotification', b'UISceneDidActivateNotification'):
        assert marker in b,marker

