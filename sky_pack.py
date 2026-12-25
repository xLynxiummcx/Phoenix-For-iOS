"""Build a local 1.26.71 Metal integration demo from the supplied game."""
from package_ios import APP, MATERIAL, DIST, ZipFile, ZIP_DEFLATED, Path, u32, shaders
import struct, hashlib, json, sys, plistlib, re

PACK=DIST/'CustomBuffers-SkyWater.mcpack'
def inject(src,fragment):
    assert '[[buffer(13)]]' not in src and '[[buffer(14)]]' not in src
    assert 'locn8)' not in src and 'locn9)' not in src
    tag='struct xlatMtlMain_'+('in' if fragment else 'out')+'\n{\n'
    assert tag in src and 'in [[stage_in]], ' in src
    varying='    float4 cbEye [[user(locn8)]];\n    float2 cbPlanes [[user(locn9)]];\n'
    if fragment:
        assert 'locn6)' not in src and '[[texture(9)]]' not in src
        varying+='    float3 cbWorld [[user(locn6)]];\n'
        args='texturecube<float> s_SkyCube [[texture(9)]], constant float4& NearFar [[buffer(13)]], '
        extra=Path('SkyWater.metal').read_text()
    else:
        assert 'v_worldPos [[user(locn6)]]' in src and '_mtl_u.u_proj' in src
        args='constant float4& NearPlane [[buffer(13)]], constant float4& FarPlane [[buffer(14)]], '
        extra='out.cbEye = _mtl_u.ViewPositionAndTime;\n    out.cbPlanes = float2(NearPlane.x, FarPlane.x);'
    return src.replace(tag,tag+varying).replace('in [[stage_in]], ','in [[stage_in]], '+args).replace('return out;',extra+'\n    return out;')

def build(path):
    with ZipFile(path) as z:
        assert plistlib.loads(z.read(APP+'Info.plist'))['CFBundleShortVersionString']=='1.26.71'
        raw=z.read(APP+'data/'+MATERIAL)
        profiles=set()
        for name in ('Sky','SunMoon','Stars','Clouds'):
            b=z.read(APP+'data/renderer/materials/'+name+'.material.bin')
            vs={v for v in re.findall(rb'#include <metal_stdlib>[^\0]*',b) if b'vertex xlatMtlMain_out' in v}
            assert len(vs)==2
            for v in vs:
                assert b'out._entryPointOutput_v_worldPos =' in v and b'[[buffer(12)]]' not in v
                assert v.count(b'in [[stage_in]], ')==v.count(b'return out;')==1
                profiles.add(v)
    result=bytearray(raw)
    original=list(shaders(raw))
    assert len(original)==16
    for i,start,end,src in reversed(original):
        changed=inject(src,raw[i]==70).encode()
        block=raw[i:start-4]+struct.pack('<I',len(changed))+changed+raw[start+u32(raw,start-4):end]
        result[i-12:end]=hashlib.sha256(block).digest()[:8]+struct.pack('<I',len(block))+block
    assert raw[raw.index(b'Opaque'):]==result[result.index(b'Opaque'):]
    manifest={'format_version':2,'header':{'name':'CustomBuffers Sky Water','description':'Metal SkyCube and camera test for iOS 1.26.71. Requires CustomBuffers 3.7.',
        'uuid':'9040a873-7247-4f6e-beca-0d34cc9de167','version':[1,0,0],'min_engine_version':[1,26,70]},
        'modules':[{'type':'resources','uuid':'5309d330-1d07-453c-b672-7587a590026d','version':[1,0,0]}]}
    DIST.mkdir(exist_ok=True)
    with ZipFile(PACK,'w',ZIP_DEFLATED) as z:
        z.writestr('manifest.json',json.dumps(manifest,indent=2))
        z.writestr(MATERIAL,result)
    with ZipFile(PACK) as z:
        assert z.testzip() is None
        data=z.read(MATERIAL)
        for (_,_,_,src),(_,_,_,changed) in zip(original,shaders(data),strict=True):
            assert changed==inject(src,'fragment xlatMtlMain_out' in src)
            assert changed.count('{')==changed.count('}')
        assert data.count(b's_SkyCube [[texture(9)]]')==data.count(b'NearPlane [[buffer(13)]]')==8
    print('Verified eight demo shader pairs and',len(profiles),'distinct stock sky vertex sources.')

if __name__=='__main__':build(Path(sys.argv[1]))

