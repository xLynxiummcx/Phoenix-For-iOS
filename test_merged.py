"""Check the combined demo material interfaces against a local stock IPA."""
import sys
from package_ios import APP, DIST, MATERIAL, PACK, ZipFile, shaders

with ZipFile(sys.argv[1]) as ipa:
    stock = ipa.read(APP + 'data/' + MATERIAL)
opaque = stock[stock.index(b'Opaque'):]
for pack, marker in [(PACK, 's_SceneDepthBuffer [[texture(15)]]'),
                     (DIST/'CustomBuffers-SkyWater.mcpack', 's_SkyCube [[texture(9)]]')]:
    with ZipFile(pack) as z:
        data = z.read(MATERIAL)
    assert data[data.index(b'Opaque'):] == opaque, pack
    fragments = [src for _,_,_,src in shaders(data) if 'fragment ' in src]
    assert len(fragments) == 8 and all(marker in f for f in fragments)
    print(pack.name, 'preserves opaque terrain and supplies eight water variants')

# Verify that the compiled receiver's reserved bindings cannot be added to water.
binary = (DIST/'Phoenix.dylib').read_bytes()
for marker in (b'dsMap [[texture(15)]]', b'ds [[buffer(29)]]', b'ds [[buffer(8)]]'):
    assert marker in binary, marker
from pathlib import Path
source = Path('DynamicShadowsIOS/Shadows.m').read_text()
guards = Path('DynamicShadowsIOS/Terrain.h').read_text()
for name in ('s_SkyCube','s_ScreenBuffer','s_SceneDepthBuffer','[[texture(14)]]','[[texture(15)]]','[[buffer(29)]]','[[buffer(8)]]'):
    assert name in guards
assert 'gameTextures[terrain->mapSlot-14] atIndex:terrain->mapSlot' in source
assert 'previous->texture atIndex:terrain->mapSlot' in source
assert b'Receiver world=' in binary and b'Terrain texture slot 1' in binary
cb = Path('Buffers.m').read_text()
sky = Path('SkyDraw.inc').read_text()
assert 'underlying=gamePass(cmd,p)' in cb
assert all('enc=gamePass(command,pass)' in src for src in (cb,sky))
assert 'render(command,renderSEL,facePass(' in sky
assert 'DSWrap(cmd,p,e)' in cb and 'DSAdvanceFrame()' in cb
print('Shared encoder routing and reserved resource checks passed')

assert b'Automatic texture repair' in binary
assert b'Original terrain + depth-matched shadows' in binary
assert 'MTLCompareFunctionEqual' in source
assert 'draw(enc);\n            [enc setDepthStencilState:overlayDepth]' in source
assert 'if(terrain->overlay) [enc setDepthStencilState:gameDepth]' in source

for mode in ('ON','OFF'):
    with ZipFile(DIST/f'Water-Demo-iOS-Shadows-{mode}.mcpack') as pack:
        material=pack.read(MATERIAL)
    assert material[material.index(b'Opaque'):]==opaque
    fragments=[s for _,_,_,s in shaders(material) if 'fragment ' in s]
    assert len(fragments)==8
    for src in fragments:
        for marker in ('s_SkyCube [[texture(9)]]','s_ScreenBuffer [[texture(14)]]',
                       's_SceneDepthBuffer [[texture(15)]]','s_SkyCube.sample(skyFilter,n,level(0.35))',
                       'float3 refl = reflect(viewDir,n)','float foam ='):
            assert src.count(marker)==1,marker
        assert src.count('{')==src.count('}')
    print(mode,'verified 8 combined SkyCube, screen, depth and foam variants')
