"""Check the Windows CB water port in the game-ready Metal materials."""
from math import sin, cos, floor, isclose
from package_ios import Path, ZipFile, PACK, MATERIAL, shaders, DIST

# Reconstruct signed separation from the two sampled depths under camera tilt.
for reverse in (False,True):
    near,far=0.05,512
    a,b=far/(far-near),-near*far/(far-near)
    if reverse:
        a,b=1-a,-b
    for pitch in (-1.2,0,0.7,1.4):
        w=(0,sin(pitch),cos(pitch))
        z=tuple(a*x for x in w)
        aa=sum(x*y for x,y in zip(w,z))/sum(x*x for x in w)
        bb=(a*3+b)-aa*3
        def linear(d):
            return abs(bb)/max(abs(a+b/d-aa),1e-8)
        for gap in (-0.1,0,0.05,0.5,0.899,0.91,4):
            t=linear(12+gap)-linear(12)
            assert isclose(t,gap,abs_tol=1e-9)
            assert (0<=t<0.9)==(0<=gap<0.9)

def fract(x):
    return x-floor(x)
def noise(x,y):
    return fract(sin(x*127.1+y*311.7)*43758.5453)
def mix(a,b,t):
    return a+(b-a)*t
def patch(x,y,time):
    phase=floor(time*0.6*8)*0.19634954
    u=floor(x*16)*0.21+sin(phase)*0.55
    v=floor(y*16)*0.21+cos(phase)*0.55
    i,j=floor(u),floor(v)
    f,g=[fract(q)**2*(3-2*fract(q)) for q in (u,v)]
    h=[noise(i+dx,j+dy) for dy in (0,1) for dx in (0,1)]
    value=mix(mix(h[0],h[1],f),mix(h[2],h[3],f),g)
    assert isclose(value,sum(noise(i+dx,j+dy)*wx*wy for dx,wx in enumerate((1-f,f))
                              for dy,wy in enumerate((1-g,g))),abs_tol=1e-10)
    return value
for x in (-3,0,1.25,15):
    for y in (-2,0.125,6):
        assert patch(x,y,0)==patch(x+0.06,y+0.06,0.2)
        assert patch(x,y,0)!=patch(x,y,0.21)
print('PASS signed depth, reversed Z, local foam cells and stepped noise')

for path in (PACK,*[DIST/f'Water-Demo-iOS-Shadows-{m}.mcpack' for m in ('OFF','ON')]):
    with ZipFile(path) as pack:
        data=pack.read(MATERIAL)
    entries=list(shaders(data))
    assert len(entries)==16
    for frag,vert in zip(entries[::2],entries[1::2]):
        fs,vs=frag[-1],vert[-1]
        assert Path('Water.metal').read_text() in fs
        assert 'out.cbLocal = in.a_position;' in vs and 'out.cbEye = _mtl_u.ViewPositionAndTime;' in vs
        for slot in (6,8,9):
            assert vs.count(f'locn{slot})')==fs.count(f'locn{slot})')==1
        for token in ('sampler s_LightMapTextureSampler','float4x4 u_viewProj;', 'NearFar [[buffer(13)]]',
                      'max(64.0,length(eyeRay)*3.0)','dfdy(ownV)','smoothstep(0.0,0.05',
                      'floor(localPos.xz*16.0)','floor(in.cbEye.w*0.6*8.0)','step(0.86,grain)',
                      'thickness >= 0.0 && thickness < 0.9','skyFilter,n,level(0.35)'):
            assert token in fs,token
    print('PASS',path.name,'8 shader pairs')
