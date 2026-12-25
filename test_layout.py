from ctypes import CDLL,c_char_p
from pathlib import Path
from zipfile import ZipFile
import sys,re,collections
classify=CDLL(str(Path('.cache/test_layout.dll').resolve())).classify
classify.argtypes=[c_char_p,c_char_p]
for arg in sys.argv[1:]:
    with ZipFile(arg) as z:
        for n in z.namelist():
            if not n.endswith('/RenderChunk.material.bin'): continue
            ss=re.findall(rb'#include <metal_stdlib>[^\0]*',z.read(n))
            counts=collections.Counter()
            for a,b in zip(ss[::2],ss[1::2],strict=True):
                v,f=(a,b) if b'vertex ' in a else (b,a)
                code=classify(v,f)
                counts[code]+=1
                if code%100:
                    assert b'[[texture(%d)]]'%(code%100) not in f
                    assert b'[[buffer(29)]]' not in f
                    assert b'[[buffer(8)]]' not in v
                    assert v.count(b'return out;')==f.count(b'return out;')==1
                    assert not classify(v,f+b'[[texture(14)]][[texture(15)]]')%100
                    assert not classify(v,f+b'[[buffer(29)]]')%100
            if arg.endswith('.ipa'):
                assert counts[40615]+counts[40515]==24
            elif Path(arg).name.lower().startswith(('newb-classic-16.57','nxh-v15.24','nxs-3.0')):
                expected = 18 if 'nxh-' in Path(arg).name.lower() else 24
                assert sum(c for k,c in counts.items() if k%100)==expected,counts
                for a,b in zip(ss[::2],ss[1::2],strict=True):
                    v,f=(a,b) if b'vertex ' in a else (b,a)
                    if b'[[texture(' not in v or b's_ScreenBuffer' in f:
                        assert classify(v,f)%100==0
                        continue
                    assert classify(v,f)%100==15
                    assert not classify(v.replace(b'RenderChunkFogAlpha',b'Other'),f)%100
                    assert not classify(v+b'[[buffer(8)]]',f)%100
                    assert not classify(v,f+b's_SkyCube')%100
                    assert b'float3 dsWorld' not in v
            elif 'izhrd' in arg.lower():
                if '/expm/' in n:
                    assert counts=={50814:52,0:8}
                else:
                    assert sum(c for k,c in counts.items() if k%100 in (14,15))==60
            elif 'stasis' in arg.lower():
                assert counts=={71015:24,0:6}
            print(n,counts)
