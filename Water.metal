// Metal port of CB/src/RenderChunk/fragment.sc. Keep the game's lit, fogged base.
float4 water = out.bgfx_FragData0;
float3 localPos = in.cbLocal;
float3 world = in.cbWorld;
float3 eyeRay = world - in.cbEye.xyz;
float3 face = normalize(cross(dfdx(localPos),dfdy(localPos)));
float3 viewDir = normalize(eyeRay);
float4 ownClip = _mtl_u.u_viewProj * float4(world,1.0);
float ownV = ownClip.y / max(ownClip.w,0.000001);
bool flipY = dfdy(ownV) * dfdy(cbPos.y) < 0.0;
float ndv = saturate(abs(dot(face,viewDir)));
float fresnel = mix(0.04,1.0,powr(1.0-ndv,5.0));
float fl = fresnel * saturate(in.v_lightmapUV.y * 1.5);
if (fl >= 0.002 && water.a > 0.0) {
    float3 n = normalize(float3(face.x,1.0,face.z));
    float3 refl = reflect(viewDir,n);
    refl.y = max(refl.y,0.02);
    float lookupDist = max(64.0,length(eyeRay)*3.0);
    float4 clip = _mtl_u.u_viewProj * float4(world + refl*lookupDist,1.0);
    if (clip.w > 0.0) {
        float2 uv = clip.xy / clip.w * 0.5 + 0.5;
        if (flipY) uv.y = 1.0-uv.y;
        float2 edgeDist = min(uv,1.0-uv);
        float edgeFade = smoothstep(0.0,0.05,min(edgeDist.x,edgeDist.y));
        // The Windows demo samples the sky along n and projects refl into the scene.
        if (s_SkyCube.get_width() > 1u) {
            constexpr sampler skyFilter(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
            water.rgb += s_SkyCube.sample(skyFilter,n,level(0.35)).rgb * fl;
        }
        if (s_ScreenBuffer.get_width() > 1u) {
            constexpr sampler cbLinear(coord::normalized,address::clamp_to_edge,filter::linear);
            float3 scene = s_ScreenBuffer.sample(cbLinear,clamp(uv,0.001,0.999),level(0.0)).rgb;
            water.rgb = mix(water.rgb,scene,edgeFade*fl);
        }
    }
}

uint2 sizeCB = uint2(s_SceneDepthBuffer.get_width(),s_SceneDepthBuffer.get_height());
uint2 pixelCB = uint2(cbPos.xy);
if (sizeCB.x > 7u && all(pixelCB < sizeCB) && in.v_color0.a < 0.95 && in.v_fog.a < 0.999) {
    // Hardware depth = a + b / clip.w, including tilted and reversed-Z projections.
    float4x4 vp = _mtl_u.u_viewProj;
    float3 w = float3(vp[0].w,vp[1].w,vp[2].w);
    float ww = dot(w,w);
    float a = dot(float3(vp[0].z,vp[1].z,vp[2].z),w) / max(ww,0.000001);
    float b = vp[3].z - a*vp[3].w;
    if (ww <= 0.000001 || abs(b) <= 0.000001) {
        a = NearFar.y / max(NearFar.y-NearFar.x,0.000001);
        b = -NearFar.x*a;
    }
    constexpr sampler pointCB(coord::normalized,address::clamp_to_edge,filter::nearest);
    float sceneZ = s_SceneDepthBuffer.sample(pointCB,(float2(pixelCB)+0.5)/float2(sizeCB),level(0.0));
    float behind = abs(b) / max(abs(sceneZ-a),0.00000001);
    float thickness = behind - abs(b) / max(abs(cbPos.z-a),0.00000001);
    if (thickness >= 0.0 && thickness < 0.9) {
        float2 cell = floor(localPos.xz*16.0);
        float tick = floor(in.cbEye.w*0.6*8.0);
        float phase = tick*0.19634954;
        float2 p = cell*0.21 + float2(sin(phase),cos(phase))*0.55;
        float2 i = floor(p);
        float2 f = fract(p);
        f = f*f*(3.0-2.0*f);
        // Evaluate the four foamNoise corner hashes together, in 00,10,01,11 order.
        float4 hx = i.x + float4(0.0,1.0,0.0,1.0);
        float4 hy = i.y + float4(0.0,0.0,1.0,1.0);
        float4 h = fract(sin(hx*127.1 + hy*311.7)*43758.5453);
        float patchNoise = mix(mix(h.x,h.y,f.x),mix(h.z,h.w,f.x),f.y);
        float grain = fract(sin(dot(cell,float2(127.1,311.7)))*43758.5453);
        float band = thickness/0.9;
        float crest = 0.16 + 0.46*patchNoise + 0.08*sin(phase);
        float edge = crest-band+(grain-0.5)*0.10;
        float fleck = step(0.86,grain)*smoothstep(-0.18,-0.10,edge);
        float foam = max(smoothstep(-0.04,0.04,edge),fleck);
        float white = max(smoothstep(0.09,0.17,edge),step(0.72,grain));
        float3 foamColor = mix(float3(0.64,0.87,0.96),float3(0.96,0.99,1.0),white);
        foam *= mix(0.78,1.0,white)*(1.0-in.v_fog.a);
        float3 lightCB = s_LightMapTexture.sample(s_LightMapTextureSampler,in.v_lightmapUV,level(0.0)).rgb;
        water.rgb = mix(water.rgb,foamColor*lightCB,foam);
        water.a = max(water.a,foam);
    }
}
out.bgfx_FragData0 = water;
