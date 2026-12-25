"""Build the two Phoenix demos from the local iOS 1.26.71 game."""
import json, plistlib, sys, uuid
from zipfile import ZipFile, ZIP_DEFLATED
from package_ios import APP, DIST, PACK, MATERIAL, make_pack, Path

with ZipFile(sys.argv[1]) as game:
    assert plistlib.loads(game.read(APP+'Info.plist'))['CFBundleShortVersionString']=='1.26.71'
    make_pack(game.read(APP+'data/'+MATERIAL))
with ZipFile(PACK) as src:
    material=src.read(MATERIAL)
    manifest=json.loads(src.read('manifest.json'))
lib=(DIST/'Phoenix.dylib').read_bytes()
assert b'Water demo shadows=' in lib
with ZipFile(DIST/'Phoenix-iOS-Demo.zip','w',ZIP_DEFLATED) as bundle:
    bundle.write(DIST/'Phoenix.dylib','Phoenix.dylib')
    bundle.write('LICENSE')
    bundle.writestr('Install.txt',"""Minecraft Bedrock iOS 1.26.71, standard graphics.
Install the included Phoenix.dylib once in Frameworks with load command
@executable_path/Frameworks/Phoenix.dylib and sign the app and library for your device.
Replace older Phoenix builds. Avoid loading separate CustomBuffers or DynamicShadows libraries.
Import either or both packs. Activate only one under Global Resources.
Fully quit and restart Minecraft after switching. Test in daylight beside water.
Both use SkyCube and screen reflections and foam. The pack sets terrain shadows at startup.
The Phoenix panel can override this during play. No INI edit is needed.
""")
    for value,uid in enumerate(('ae2427de-f3ec-46d5-baa6-1ebc36ea32ab','c1754b8f-3793-48f5-8258-c5794bf656aa')):
        mode=('OFF','ON')[value]
        assert uid.encode() in lib
        assert f'@"{uid}"]) return @{value};' in Path('Loader.m').read_text()
        manifest['header']['version']=manifest['modules'][0]['version']=[1,2,0]
        manifest['header'].update(name=f'CB Water iOS - Shadows {mode}',uuid=uid,
            description=f'SkyCube reflections and animated pixel foam. Terrain shadows {mode}. Requires demo Phoenix on iOS 1.26.71. Restart after activation.')
        manifest['modules'][0]['uuid']=str(uuid.uuid5(uuid.UUID(uid),'resources'))
        dest=DIST/f'Water-Demo-iOS-Shadows-{mode}.mcpack'
        with ZipFile(dest,'w',ZIP_DEFLATED) as out:
            out.writestr('manifest.json',json.dumps(manifest,indent=2))
            out.writestr(MATERIAL,material)
        with ZipFile(dest) as check:
            assert check.testzip() is None and check.read(MATERIAL)==material
            assert json.loads(check.read('manifest.json'))['header']['uuid']==uid
        bundle.write(dest,dest.name)
        print('Verified',dest)
with ZipFile(DIST/'Phoenix-iOS-Demo.zip') as check:
    assert check.testzip() is None
