#pragma once
#include <stdbool.h>
#include <math.h>
#include <string.h>

typedef struct { float nearZ,farZ; } CBPlanes;

static inline bool cbSkyDue(unsigned long long tick,unsigned long long last,unsigned long long retry) {
    return tick>=retry && (!last || (tick>=last && tick-last>=8));
}

// Column-major perspective matrix, Metal and D3D depth range [0,1].
// Solving at both endpoints also handles reversed Z and either handedness.
static inline bool cbCamera(const float *p,CBPlanes *result) {
    float a=p[10],b=p[14],c=p[11],d=p[15];
    if (!isfinite(a)||!isfinite(b)||!isfinite(c)||!isfinite(d)||fabsf(c)<=1e-5f) return false;
    float z0=fabsf(b)/fmaxf(fabsf(a),1e-12f);
    float z1=fabsf(d-b)/fmaxf(fabsf(c-a),1e-12f);
    float n=fminf(z0,z1),f=fmaxf(z0,z1);
    if (!(n>0 && f>n && n<1e6f)) return false;
    result->nearZ=n;
    result->farZ=fminf(f,1e7f);
    return true;
}
static inline unsigned cbSide(float x,unsigned fallback) {
    return (x>=8 && x<=1024 && x==floorf(x)) ? (unsigned)x : fallback;
}
enum { CBPair, CBNear, CBFar, CBFace, CBSide, CBProj, CBFields };
static inline void cbWriteValue(void *dst,unsigned bytes,int field,CBPlanes planes,int face,unsigned side) {
    float v[4]={0};
    if (field==CBPair || field==CBNear) { v[0]=planes.nearZ; v[1]=planes.farZ; }
    if (field==CBFar) v[0]=planes.farZ;
    if (field==CBFace) { v[0]=(float)face; v[1]=face<0 ? 0 : (float)side; }
    if (field==CBSide) v[0]=(float)side;
    if (bytes<=sizeof v) memcpy(dst,v,bytes);
}
