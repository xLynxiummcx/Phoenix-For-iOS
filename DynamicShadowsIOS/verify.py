"""Check the standalone binary and optionally the stock terrain shader interface."""
import hashlib
import re
import sys
from pathlib import Path
from zipfile import ZipFile

root = Path(__file__).resolve().parent
sys.path.insert(0, str(root.parent))
from finish_ipa import check_code
from package_ios import commands, u32, APP, MATERIAL

merged = sys.argv[1:2] == ['--merged']
if merged:
    sys.argv.pop(1)
dist = (root.parent if merged else root) / 'dist'
name = 'Phoenix.dylib' if merged else 'DynamicShadows.dylib'
b = (dist / name).read_bytes()
cmds = list(commands(b))
assert u32(b, 4) == 0x0100000C and u32(b, 12) == 6
assert any(t == 13 and c[24:].rstrip(b'\0') == b'@executable_path/Frameworks/'+name.encode() for t,c in cmds)
assert any(t == 50 and u32(c,8) == 2 and u32(c,12) == 14 << 16 for t,c in cmds)
for t,c in cmds:
    if t == 12:
        assert c[24:].startswith((b'/usr/lib/',b'/System/Library/Frameworks/'))
for marker in (b'__mod_init_func', b'DynamicShadows.ini', b'DynamicShadows.log',
               b'dsMap.sample(nearestDepth', b'dsProject', b'Terrain pipeline ready',
               b'preview 7', b'Shadow map encoded append=', b'indirectBufferOffset:',
               b'nextDrawable', b'float illumination=mix', b'held=%d', b'ds.eye.xyz',
               b'Live preview', b'No shadow receiver', b'dot(slope,tap-uv)',
               b'UIKit.framework', b'DSOverlay', b'Apply & save', b'gui_corner', b'gui_scale',
               b'Open Dynamic Shadows', b'Quality', b'Lighting', b'Color', b'Fading', b'GUI',
               b'Clock layout ', b'Projected SunMoon', b'gametimeofday', b'builtin_minecrafttimeofday',
               b'Newb', b'dsSky.camera', b'Clock %@ phase',
               b'SunMoon direction', b's_SunMoonTexture.sample(', b'dsSky.count'):
    assert marker in b, marker
assert (root / 'DynamicShadows.ini').read_bytes() == (dist / 'DynamicShadows.ini').read_bytes()
panel=(root/'Panel.inc').read_text(encoding='utf-8')
renderer=(root/'Shadows.m').read_text(encoding='utf-8')
fields=set(re.findall(r'\{"([a-z_]+)","',panel))
assert fields==set(re.findall(r'^([a-z_]+)=',(root/'DynamicShadows.ini').read_text(),re.M))
assert fields-{'preset','gui_scale','gui_opacity','gui_margin','gui_corner'} <= set(re.findall(r'setting\(@"([a-z_]+)"',renderer))
assert '[config setDictionary:draft]' in panel.split('- (void)changed {')[1].split('- (void)resetDraft')[0]
print('Panel defaults and renderer key checks passed:',len(fields))
print("arm64 iOS 14, verified signed pages", check_code(b))
print("SHA256", hashlib.sha256(b).hexdigest())

if len(sys.argv) > 1:
    with ZipFile(sys.argv[1]) as ipa:
        sources = re.findall(rb'#include <metal_stdlib>[^\x00]*', ipa.read(APP+'data/'+MATERIAL))
        sky = re.findall(rb'#include <metal_stdlib>[^\x00]*', ipa.read(APP+'data/renderer/materials/SunMoon.material.bin'))
    assert sum(b's_SunMoonTexture.sample(' in s for s in sky) == 2
    sky_vs = [s for s in sky if b'vertex ' in s]
    assert len(sky_vs) == 2
    for s in sky_vs:
        for token in (b'out._entryPointOutput_v_worldPos =',b'out._entryPointOutput_v_texcoord0 =',
                      b'[[buffer(0)]])',b'return out;',b'using namespace metal;'):
            assert s.count(token)==1,token
        assert b'[[buffer(8)]]' not in s
    print("SunMoon source checks passed for both vertex and fragment variants")
    vertices = [s for s in sources if b'vertex ' in s]
    fragments = [s for s in sources if b's_LightMapTexture.sample(' in s]
    assert (len(vertices), len(fragments)) == (40, 24)
    for s in vertices + fragments:
        assert s.count(b'return out;') == s.count(b'using namespace metal;') == 1
    for s in vertices:
        prefix=s.split(b'float4x4 u_model[4];',1)[0].split(b'struct _Global',1)[1]
        assert 16*prefix.count(b'float4 ')+64*prefix.count(b'float4x4 ')+48==368
        if b'in.i_data1.w' in s:
            assert b'float4(in.i_data1.w, in.i_data2.w, in.i_data3.w, 1.0)' in s
        assert b'RenderChunkFogAlpha' in s and b'[[buffer(0)]])' in s
        assert b'out._entryPointOutput_v_worldPos =' in s and b'[[buffer(8)]]' not in s
        assert re.search(rb'float3 _entryPointOutput_v_worldPos \[\[user\(locn[56]\)\]\]',s)
    for s in fragments:
        for token in (b'struct xlatMtlMain_in\n{', b'in [[stage_in]],', b'v_lightmapUV',
                      b'v_fog', b'out.bgfx_FragData0 =', b'LightWorldSpaceDirection'):
            assert token in s, token
        assert b'[[texture(15)]]' not in s and b'[[buffer(29)]]' not in s
    depth = [s for s in sources if b'fragment ' in s and s not in fragments]
    assert len(depth) == 16
    assert sum(b'fragment xlatMtlMain_out xlatMtlMain()' in s for s in depth) == 8
    assert sum(b'discard_fragment' in s and b's_MatTexture.sample(' in s for s in depth) == 8
    for s in vertices:
        assert b'[[attribute(1)]]' in s
        if b'in.i_data1' in s:
            assert all(b'[[attribute(%d)]]' % i in s for i in (4,5,6))
    print("Stock terrain source checks passed for 40 vertex, 24 lit and 16 depth/cutout fragment shaders")

if len(sys.argv) > 2:
    import struct
    with ZipFile(sys.argv[2]) as pack:
        for name in ('RenderChunk','Sky','SunMoon'):
            data=pack.read('renderer/materials/'+name+'.material.bin')
            offsets=[]
            for match in re.finditer(rb'#include <metal_stdlib>[^\x00]*',data):
                src=match.group()
                if b'float4 TimeOfDay;' not in src:
                    continue
                start=max(data.rfind(tag,0,match.start()) for tag in (b'VSH\x05',b'FSH\x05'))
                assert start>=0
                count=struct.unpack_from('<H',data,start+8)[0]
                pos=start+10
                fields={}
                for _ in range(count):
                    size=data[pos]
                    field=data[pos+1:pos+1+size]
                    pos+=1+size
                    kind,_,slot,_=struct.unpack_from('<BBHH',data,pos)
                    pos+=6
                    if kind&15==2:
                        fields[field]=slot
                length=struct.unpack_from('<I',data,pos)[0]
                assert match.group() in data[pos+4:pos+4+length]
                prefix=src.split(b'struct _Global',1)[1].split(b'float4 TimeOfDay;',1)[0]
                offset=sum((64 if mat else 16)*int(num or 1) for mat,num in
                           re.findall(rb'float4(x4)?\s+\w+(?:\[(\d+)\])?;',prefix))
                assert fields[b'TimeOfDay']==offset,(name,offset,fields)
                offsets.append(offset)
            assert offsets
            print(name,len(offsets),'clock layouts verified at byte offsets',sorted(set(offsets)))
