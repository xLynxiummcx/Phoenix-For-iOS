#pragma once
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include <stdbool.h>

// Match actual stage interfaces. Keep the pack's existing varyings intact.
typedef struct { int location,slot,lightLocation,fogLocation; bool reuse,packedLight,fog,model; } DSInterface;
static inline bool dsModelVertex(const char *v){
    return v && strstr(v,"RenderChunkFogAlpha") && strstr(v,"ViewPositionAndTime") &&
        strstr(v,"float3 a_position [[attribute(1)]]") && strstr(v,"float2 a_texcoord1 [[attribute(3)]]") &&
        strstr(v,"vertex xlatMtlMain_out xlatMtlMain(") && strstr(v,"struct xlatMtlMain_out\n{") &&
        strstr(v,"constant _Global& _mtl_u [[buffer(0)]],") && strstr(v,"[[texture(") &&
        strstr(v,"_mtl_u.u_model[0] * float4(in.a_position, 1.0)") && strstr(v,"_mtl_u.u_viewProj *") &&
        strstr(v,"out._entryPointOutput_v_lightmapUV =") && strstr(v,"return out;") &&
        !strstr(v,"in.i_data") && !strstr(v,"[[buffer(8)]]");
}
static inline bool dsTerrainVertex(const char *v){
    if(dsModelVertex(v)) return true;
    return v && strstr(v,"out._entryPointOutput_v_worldPos =") &&
        strstr(v,"[[buffer(0)]])") && !strstr(v,"[[buffer(8)]]") &&
        (strstr(v,"RenderChunkFogAlpha") ||
         (strstr(v,"float3 a_position [[attribute(1)]]") && strstr(v,"float2 a_texcoord1 [[attribute(3)]]") &&
          strstr(v,"ViewPositionAndTime") && strstr(v,"_mtl_u.u_viewProj *") &&
          (strstr(v,"_mtl_u.u_model[0]") || strstr(v,"in.i_data0"))));
}
static inline int dsLocation(const char *src,const char *prefix){
    const char *p=strstr(src,prefix);
    if(!p) return -1;
    p+=strlen(prefix);
    char *end;
    long n=strtol(p,&end,10);
    return end!=p && n>=0 && n<32 && !strncmp(end,")]]",3) ? (int)n : -1;
}
static inline DSInterface dsInterface(const char *v,const char *f){
    DSInterface r={0};
    if(!f || !dsTerrainVertex(v) || !strstr(f,"out.bgfx_FragData0 =") ||
       !strstr(f,"in [[stage_in]],") || !strstr(f,"return out;") ||
       strstr(f,"[[buffer(29)]]") || strstr(f,"s_ScreenBuffer") ||
       strstr(f,"s_SceneDepthBuffer") || strstr(f,"s_SkyCube")) return r;
    r.model=dsModelVertex(v);
    if(r.model){
        if(!strstr(f,"s_MatTexture") || !strstr(f,"fragment xlatMtlMain_out xlatMtlMain(")) return r;
        r.lightLocation=dsLocation(v,"float2 _entryPointOutput_v_lightmapUV [[user(locn");
        if(r.lightLocation<0) return r;
        r.fogLocation=dsLocation(v,"float4 _entryPointOutput_v_fog [[user(locn");
        r.fog=r.fogLocation>=0;
        // Add a varying only to the depth-matched overlay.
        for(r.location=0;r.location<31;r.location++){
            char tag[32];
            snprintf(tag,sizeof(tag),"[[user(locn%d)",r.location);
            if(!strstr(v,tag)) break;
        }
        if(r.location==31) return r;
    }else{
        r.location=dsLocation(v,"float3 _entryPointOutput_v_worldPos [[user(locn");
        if(r.location<0) return r;
        int input=dsLocation(f,"float3 v_worldPos [[user(locn");
        r.reuse=input==r.location;
        if(!r.reuse){
            if(input>=0 || (!strstr(f,"LightWorldSpaceDirection") && !strstr(f,"s_LightMapTexture.sample("))) return r;
            // A pack may export world position only from the vertex stage.
            char tag[32];
            snprintf(tag,sizeof(tag),"[[user(locn%d)",r.location);
            if(strstr(f,tag) || !strstr(f,"struct xlatMtlMain_in\n{")) return r;
        }
        r.packedLight=strstr(v,"_entryPointOutput_v_rawTexcoord1") &&
            strstr(v,"GameTimeOfDay") && strstr(f,"float4 v_texcoord0 [[") &&
            strstr(f,"s_MatTexture.sample(");
        if(!r.packedLight && !strstr(f,"float2 v_lightmapUV [[")) return r;
        r.fog=strstr(f,"float4 v_fog [[")!=NULL;
    }
    if(!strstr(f,"[[texture(15)]]")) r.slot=15;
    else if(!strstr(f,"[[texture(14)]]")) r.slot=14;
    return r;
}
