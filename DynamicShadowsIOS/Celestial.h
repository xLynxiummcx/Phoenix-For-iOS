#pragma once
#include <math.h>
#include <stdint.h>

// Same layout as the Metal capture buffer. Each pair of float4s stores
// world position and UV. Vertex invocations can arrive in any order.
typedef struct { float x,y,z,w,u,v,pad[2]; } SkyVertex;
typedef struct { uint32_t count,pad[3]; SkyVertex points[16]; float camera[16]; } SkyCapture;
_Static_assert(sizeof(SkyCapture)==592,"Metal sky capture layout");

static int skyDirection(const SkyCapture *capture,float result[2]){
    unsigned n=capture->count;
    if(n<3 || n>16) return 0;
    const SkyVertex *a=capture->points;
    for(unsigned i=1;i<n;i++) for(unsigned j=i+1;j<n;j++){
        const SkyVertex *b=a+i,*c=a+j;
        float bx=b->x-a->x, by=b->y-a->y, bz=b->z-a->z;
        float cx=c->x-a->x, cy=c->y-a->y, cz=c->z-a->z;
        float x=by*cz-bz*cy, y=bz*cx-bx*cz, z=bx*cy-by*cx;
        float length=hypotf(x,y), facing=x*a->x+y*a->y+z*a->z;
        if(!(length>1e-5f && length>=fabsf(z) && fabsf(facing)>1e-6f)
           || !isfinite(length) || !isfinite(facing)) continue;
        // Stock moon phases occupy one tile of an atlas. Convert the
        // outward moon normal to the sun direction before applying night gain.
        float du=fmaxf(fabsf(b->u-a->u),fabsf(c->u-a->u));
        float dv=fmaxf(fabsf(b->v-a->v),fabsf(c->v-a->v));
        float sign=(facing<0?-1.f:1.f)*(fmaxf(du,dv)<.75f?-1.f:1.f);
        result[0]=sign*x/length;
        result[1]=sign*y/length;
        return 1;
    }
    return 0;
}
