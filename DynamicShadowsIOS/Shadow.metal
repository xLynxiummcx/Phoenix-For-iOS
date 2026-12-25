struct DSParams {
    float4 center, right, up, light, tint, fade, eye;
};
inline float3 dsProject(float3 p, constant DSParams& s) {
    float3 v=(p-s.center.xyz)/s.center.w;
    return float3(dot(v,s.right.xyz),dot(v,s.up.xyz),0.5-0.25*dot(v,s.light.xyz));
}
// RECEIVER
{
    float3 q=dsProject(in.dsWorld,ds);
    float dist=length(in.dsWorld-ds.center.xyz)/ds.center.w;
    float texel=1.0/float(dsMap.get_width());
    float3 normal=cross(dfdx(in.dsWorld),dfdy(in.dsWorld));
    normal*=rsqrt(max(dot(normal,normal),1e-16f));
    if(dot(normal,in.dsWorld-ds.eye.xyz)>0.0) normal=-normal;
    bool twoSided=ds.eye.w>0.5;
    float nl=dot(normal,ds.light.xyz);
    float side=twoSided?0.0:(1.0-smoothstep(-0.30,0.30,nl))*(1.0-saturate(normal.y));
    float back=twoSided?0.0:1.0-smoothstep(-0.25,0.0,nl);
    // Predict receiver depth at each actual texel center. A single reference
    // depth across the filter footprint shadows a flat floor at grazing sun.
    float ground=twoSided?0.0:smoothstep(0.96,0.999,normal.y);
    float incidence=mix(smoothstep(0.04,0.20,abs(nl)),1.0,ground);
    float2 axes=float2(dot(normal,ds.right.xyz),-dot(normal,ds.up.xyz));
    float2 slope=axes*(0.5*incidence*sign(nl)/max(abs(nl),0.04));
    float2 uv=q.xy*float2(0.5,-0.5)+0.5+axes*((1.0-incidence)*texel);
    constexpr sampler nearestDepth(coord::normalized,address::clamp_to_edge,filter::nearest);
    float visibility=0.0, total=0.0;
    float2 pixel=uv/texel, cell=floor(pixel)+0.5;
    float radius=clamp(0.65+ds.up.w,0.90,2.5);
    int span=radius>1.5?2:1;
    float2 threshold=mix(float2(0.012,0.020),float2(0.016,0.030)/max(nl,0.035),ground)
        *max(ds.right.w/0.85,0.05);
    // Continuous weights go to zero before a texel leaves the footprint.
    for(int y=-span;y<=span;y++)
        for(int x=-span;x<=span;x++){
            float2 delta=cell+float2(x,y)-pixel;
            float2 weights=saturate(1.0-abs(delta)/radius);
            weights=weights*weights*(3.0-2.0*weights);
            float weight=weights.x*weights.y;
            float2 tap=(cell+float2(x,y))*texel;
            float ref=q.z+dot(slope,tap-uv);
            float blocker=dsMap.sample(nearestDepth,tap,level(0.0));
            float separation=(ref-blocker)*(4.0*ds.center.w);
            float lit=1.0-smoothstep(threshold.x,threshold.y,separation);
            visibility+=weight*((all(tap>0.0)&&all(tap<1.0)&&ref>0.0&&ref<1.0)?lit:1.0);
            total+=weight;
        }
    float direct=visibility/max(total,1e-6f);
    float illumination=mix(direct*(1.0-0.82*side),0.18,back);
    float amount=saturate(1.0-illumination)*ds.light.w*(1.0-smoothstep(ds.fade.x,1.0,dist));
    amount*=1.0-ds.fade.y*smoothstep(0.3,1.0,in.v_lightmapUV.x);
    amount*=mix(1.0,smoothstep(0.0,0.8,in.v_lightmapUV.y),ds.fade.z);
    amount*=1.0-ds.fade.w*saturate(in.v_fog.w);
    out.bgfx_FragData0.xyz=mix(out.bgfx_FragData0.xyz,ds.tint.xyz,saturate(amount));
}
