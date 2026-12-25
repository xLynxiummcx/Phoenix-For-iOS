"""Correct only NXH 15.24's iOS reflection coordinate. Keep all shader offsets."""
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED
import json, re, struct, sys, hashlib

OUT=Path('dist/NXH-15.24-iOS-Y.mcpack')
OLD=b'.w)) * 0.5;'
NEW=b'.w)) * float2(0.5,-0.5);'
IDS={17733509206562847134,11515091028269386741}
MSL=re.compile(rb'#include <metal_stdlib>[^\x00]*')
def fingerprint(src):
    h=14695981039346656037
    for c in src:
        if c>32: h=((h^c)*1099511628211)&0xffffffffffffffff
    return h

def correct(b):
    result=bytearray(b)
    count=0
    for m in MSL.finditer(b):
        shader=m.group()
        if b's_ScreenBuffer.sample(' not in shader: continue
        assert fingerprint(shader) in IDS and shader.count(OLD)==1
        assert b's_ScreenBuffer [[texture(5)]]' in shader
        assert b's_ScreenBuffer.sample(s_ScreenBufferSampler' in shader
        start=b.rfind(b'FSH\x05',0,m.start())
        assert start>12 and struct.unpack_from('<I',b,m.start()-4)[0]==len(shader)
        end=start+struct.unpack_from('<I',b,start-4)[0]
        assert end==m.end()+4
        # Borrow indentation on the projection line, preserving all length fields.
        pos=shader.rfind(b'\n',0,shader.index(OLD))+1
        extra=len(NEW)-len(OLD)
        assert shader[pos:pos+extra]==b' '*extra
        revised=shader[:pos]+shader[pos+extra:].replace(OLD,NEW)
        assert len(revised)==len(shader) and fingerprint(revised) not in IDS
        assert revised.split()==shader.replace(OLD,NEW).split()
        result[m.start():m.end()]=revised
        result[start-12:start-4]=hashlib.sha256(result[start:end]).digest()[:8]
        count+=1
    assert count==6 and len(result)==len(b)
    return bytes(result)

def build(path):
    assert path.resolve()!=OUT.resolve()
    OUT.parent.mkdir(exist_ok=True)
    with ZipFile(path) as src:
        manifest=json.loads(src.read('manifest.json'))
        assert manifest['header']['uuid']=='8f93cb2d-7a4f-4e30-a506-67c7af9a56a3'
        assert manifest['header']['version']==[0,15,24]
        manifest['header'].update(name='Newb x Horizon 15.24 - iOS Y',uuid='d3f03557-e685-4bdf-ab4d-ec1f0acbdac5')
        manifest['modules'][0]['uuid']='0e0f8218-6609-4740-9e08-de41b7cb02eb'
        updates={'manifest.json':json.dumps(manifest,indent=2).encode()}
        for n in src.namelist():
            if n.endswith('renderer/materials/RenderChunk.material.bin'):
                updates[n]=correct(src.read(n))
        assert len(updates)==9
        with ZipFile(OUT,'w',ZIP_DEFLATED) as dst:
            for n in src.namelist(): dst.writestr(n,updates[n] if n in updates else src.read(n))
        with ZipFile(OUT) as check:
            assert check.testzip() is None and check.namelist()==src.namelist()
            for n in src.namelist():
                data=check.read(n)
                assert data==(updates[n] if n in updates else src.read(n))
                if n in updates and n!='manifest.json':
                    assert sum(NEW in m.group() for m in MSL.finditer(data))==6
    print('Verified 48 NXH Metal shaders across 8 materials. All other assets unchanged.')

if __name__=='__main__': build(Path(sys.argv[1]))
