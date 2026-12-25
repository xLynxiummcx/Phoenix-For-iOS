"""Derive exact transparent shader body identifiers without shipping game assets."""
from package_ios import *

def fingerprint(body):
    value=14695981039346656037
    for c in body.encode():
        if c>32:
            value=((value^c)*1099511628211)&0xffffffffffffffff
    return value

def body(src):
    return src[src.index('xlatMtlMain_out out = {};'):src.index('return out;')]

with ZipFile(Path(sys.argv[1])) as z:
    assert plistlib.loads(z.read(APP+'Info.plist'))['CFBundleShortVersionString']=='1.26.71'
    ids={}
    for n in ['RenderChunk','RenderChunkBillboard','TextureShiftRenderChunk']:
        b=z.read(APP+'data/renderer/materials/'+n+'.material.bin')
        entries=list(shaders(b))
        assert len(entries)==(8 if n.startswith('Texture') else 16)
        for j in range(0,len(entries),2):
            src=entries[j][-1]
            slot=7 if n.startswith('Texture') else 6
            assert f'float3 _entryPointOutput_v_worldPos [[user(locn{slot})]]' in entries[j+1][-1]
            assert f'locn{slot})' not in src
            for token in ['u_view;', 'u_invProj;', 'u_proj;', 'v_color0','v_lightmapUV','v_fog','in [[stage_in]], ','struct xlatMtlMain_in','out.bgfx_FragData0 =']:
                assert token in src,token
            key=fingerprint(body(src))
            assert ids.setdefault(key,slot)==slot
        print(n,len(entries)//2,'transparent pairs')
    for n in z.namelist():
        if not n.endswith('.material.bin'): continue
        raw=z.read(n)
        for match in re.finditer(rb'fragment xlatMtlMain_out [^\x00]+?return out;',raw):
            src=match.group().decode()
            if 'xlatMtlMain_out out = {};' not in src: continue
            if fingerprint(body(src)) in ids:
                assert n.split('/')[-1].split('.')[0] in ['RenderChunk','RenderChunkBillboard','TextureShiftRenderChunk'],n
                assert match.start()<raw.index(b'Opaque'),n
    # Legacy fragment-only injection has no additional vertex varyings.
    shader=(Path('Water.metal').read_text().replace('in.cbEye.w','cbSeconds')
            .replace('in.cbEye.xyz','_mtl_u.u_invView[3].xyz')
            .replace('in.cbLocal','in.cbWorld'))
    Path('.cache/Demo.h').write_text('static int worldSlot(uint64_t h) { switch (h) {\n'+
        ''.join(f'case {key}ULL: return {slot};\n' for key,slot in ids.items())+
        'default: return 0; } }\nstatic NSString *const effect = @'+json.dumps(shader)+';\n')
    print('Checked unique shader bodies:',len(ids))
