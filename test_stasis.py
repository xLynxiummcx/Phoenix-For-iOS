"""Compare the runtime loader with the offline Stasis repair, without writing a pack."""
from zipfile import ZipFile
from texture_test_helper import apply
from stasis_pack import repair
import sys,re

count=total=0
with ZipFile(sys.argv[1]) as pack:
    for name in pack.namelist():
        if not name.endswith('/RenderChunk.material.bin'):continue
        raw=pack.read(name)
        sources=re.findall(rb'#include <metal_stdlib>[^\0]*',raw)
        fragments=[s for s in sources if b'fragment ' in s and b's_MatTexture.sample(' in s]
        assert len(fragments)==24
        for f in fragments:
            prefix=f.split(b'fragment xlatMtlMain_out xlatMtlMain(')[0]
            assert len(prefix)<len(f)
            for field in (b'float3 v_worldPos',b'float4 v_texcoord0',b'float4 v_fog'):
                assert field in prefix
        expected,n=repair(raw)
        fixed,num=apply(raw)
        assert num==n and fixed==expected,(name,num,n)
        assert apply(fixed)==(fixed,0)
        assert not apply(raw[:raw.rfind(b'FSH\x05')+12])[1]
        count+=1
        total+=num
assert count==11 and total==1078
print(count,'profiles identical to offline repair,',total,'bindings')
for arg in sys.argv[2:]:
    with ZipFile(arg) as pack:
        for name in pack.namelist():
            if name.endswith('/RenderChunk.material.bin'):
                raw=pack.read(name)
                assert apply(raw)==(raw,0)
    print(arg,'unchanged')
