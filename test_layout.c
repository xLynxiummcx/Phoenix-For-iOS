#include "DynamicShadowsIOS/Terrain.h"
__declspec(dllexport) int classify(const char *vs,const char *fs){
    DSInterface r=dsInterface(vs,fs);
    return r.slot + 100*r.location + 10000*r.reuse + 20000*r.packedLight + 40000*r.fog;
}
#include "TextureRepair.h"
__declspec(dllexport) int correctBindings(unsigned char *data,size_t size,PhoenixDigest digest){
    return phoenixRepairTextures(data,size,digest);
}
