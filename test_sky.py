"""Round-trip the face projection embedded in the dylib against DX11 cube directions."""
from pathlib import Path
import re

b=Path('dist/Phoenix.dylib').read_bytes()
formula=b.split(b'float3 v=f==0?',1)[1].split(b';out.gl_Position',1)[0].decode()
expressions=re.split(r':(?:f==[1-5]\?)?',formula)
assert len(expressions)==6
def project(expr,p):
    if expr=='p':
        return p
    assert expr.startswith('float3(') and expr.endswith(')')
    return tuple((-1 if c.startswith('-') else 1)*p['xyz'.index(c[-1])] for c in expr[7:-1].split(','))

count=0
for x in [-1,-.75,0,.5,1]:
    for y in [-1,-.3,0,.9,1]:
        rays=[(1,y,-x),(-1,y,x),(x,1,-y),(x,-1,y),(x,y,1),(-x,y,-1)]
        for expr,ray in zip(expressions,rays):
            assert project(expr,ray)==(x,y,1)
            count+=1
print('PASS',count,'cube face center, edge and interior round trips')
for marker in (b'CB_SkyFace [[buffer(12)]]',b'SkyCube captured 6 faces',b'NearFar=(',b'setFragmentBytes:length:atIndex:',b'setVertexBytes:length:atIndex:',b'textureCubeDescriptorWithPixelFormat:size:mipmapped:'):
    assert marker in b,marker

# Check the diagnostic readback orientation against the compiled Metal projection.
assert b'SkyCube check' in b
raw=Path('SkyCheck.inc').read_text().split('pairs[][5]=',1)[1].split(';',1)[0]
pairs=[tuple(map(int,row.split(','))) for row in re.findall(r'\{([0-9,]+)\}',raw)]
assert len(pairs)==12
assert len({(row[k],row[k+1]) for row in pairs for k in (0,2)})==24
def direction(f,e,i,n):
    t=2*i+1-n
    x,y=[(-n,-t),(n,-t),(t,n),(t,-n)][e]
    ray=[(n,y,-x),(-n,y,x),(x,n,-y),(x,-n,y),(x,y,n),(-x,y,-n)][f]
    assert project(expressions[f],ray)==(x,y,n)
    return ray
for n in (8,31,64):
    for a,e,c,g,rev in pairs:
        for i in range(n):
            assert direction(a,e,i,n)==direction(c,g,n-1-i if rev else i,n)
print('PASS all 12 SkyCube edge orientations at three resolutions')
# Regression checks for separate camera and capture pipeline creation.
sky=Path("Sky.inc").read_text()
cb=Path("Buffers.m").read_text()
draw=Path("SkyDraw.inc").read_text()
assert "Library camera=originalSource(dev,sel,src,opts,out);" in sky
assert "CBRememberSkyVertex(camera,capture)" in sky and "return camera;" in sky
assert "face.vertexFunction=capture" in cb and "desc.vertexFunction=" not in cb
assert "CBLayout cubeLayout=shaderLayout(cubeReflection)" in cb
assert "uniforms=!layout.face && !cubePipeline" in cb
visible=draw.split("// The visible sky",1)[1].split("for (int f=0;f<6;f++)",1)[0]
assert visible.index("draw(enc)")<visible.index("beginSky(")
assert "bindScene" not in visible and "bindUniforms" not in visible
assert draw.count("bindUniforms(")==1 and "bindUniforms(e,&bindings,&cubeLayout,camera,f,n,NO)" in draw
assert "cbSkyDue(frame.tick,lastCapture,retryAt)" in sky
assert b"Sky capture missing face input" in b
print("PASS camera and cubemap binding paths")
