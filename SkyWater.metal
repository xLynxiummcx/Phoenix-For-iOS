// Demo on top of the vanilla transparent terrain material.
float3 cbWorldPos = in.cbWorld;
float3 cbFaceNormal = normalize(cross(dfdx(cbWorldPos), dfdy(cbWorldPos)));
float3 cbIncident = normalize(cbWorldPos - in.cbEye.xyz);
if (abs(cbFaceNormal.y) > 0.90 && cbIncident.y < 0.0 &&
    in.v_color0.a < 0.99 && out.bgfx_FragData0.a > 0.0) {
    float2 cbRipple = sin(cbWorldPos.xz*1.5 + in.cbEye.w*float2(0.5,0.4))
                    + 0.4*cos(cbWorldPos.zx*3.1 - in.cbEye.w*0.8);
    float3 cbNormal = normalize(float3(0.022*cbRipple.x,1.0,0.022*cbRipple.y));
    float3 cbDirection = reflect(cbIncident,cbNormal);
    constexpr sampler cbSampler(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
    float3 cbSky = s_SkyCube.sample(cbSampler,cbDirection,level(0.5)).rgb;
    float cbFresnel = powr(saturate(1.0+cbIncident.y),4.0);
    float cbRange = saturate((length(cbWorldPos-in.cbEye.xyz)-NearFar.x)/max(0.001,NearFar.y-NearFar.x));
    float cbWeight = (0.22+0.72*cbFresnel)*(1.0-cbRange)*(1.0-saturate(in.v_fog.a));
    if (!(NearFar.x>0.0 && NearFar.y>NearFar.x) ||
        any(abs(in.cbPlanes-NearFar.xy)>max(float2(0.001),NearFar.xy*0.002))) {
        out.bgfx_FragData0 = float4(1.0,0.05,0.5,1.0);
    } else if (s_SkyCube.get_width()<=1u) {
        out.bgfx_FragData0 = float4(1.0,0.45,0.0,1.0);
    } else {
        out.bgfx_FragData0.rgb = mix(out.bgfx_FragData0.rgb,cbSky,cbWeight);
        out.bgfx_FragData0.a = mix(out.bgfx_FragData0.a,1.0,cbWeight);
    }
}
