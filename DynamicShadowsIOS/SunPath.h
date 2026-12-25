#pragma once
#include <math.h>
#include "Celestial.h"

static int phaseDirection(float phase,float xy[2]){
    if(!(phase>=0 && phase<=1)) return 0;
    float angle=phase*6.28318530718f;
    xy[0]=-sinf(angle); xy[1]=cosf(angle);
    return 1;
}

// Recover a disc center in homogeneous coordinates, then solve the
// camera's X,Y,W rows for a world-space ray. Translation is excluded.
static int projectedDirection(const SkyCapture *s,float xy[2]){
    if(s->count<3 || s->count>16) return 0;
    const SkyVertex *a=0,*b=0;
    float longest=0;
    for(unsigned i=0;i<s->count;i++) for(unsigned j=0;j<i;j++){
        const SkyVertex *p=s->points+i,*q=s->points+j;
        float du=fabsf(p->u-q->u),dv=fabsf(p->v-q->v);
        if(du*dv>longest){longest=du*dv;a=p;b=q;}
    }
    if(!a) return 0;
    float sign=fmaxf(fabsf(a->u-b->u),fabsf(a->v-b->v))<.75f?-1:1;
    float x=sign*(a->x+b->x), y=sign*(a->y+b->y), w=sign*(a->w+b->w);
    const float *m=s->camera;
    float A=m[5]*m[11]-m[7]*m[9], B=m[7]*m[8]-m[4]*m[11], C=m[4]*m[9]-m[5]*m[8];
    float det=m[0]*A+m[1]*B+m[3]*C;
    float rx=x*A+y*B+w*C;
    float ry=x*(m[9]*m[3]-m[11]*m[1])+y*(m[11]*m[0]-m[8]*m[3])+w*(m[8]*m[1]-m[9]*m[0]);
    float len=hypotf(rx,ry);
    if(!(fabsf(det)>1e-8f && len>1e-5f) || !isfinite(det) || !isfinite(len)) return 0;
    xy[0]=copysignf(1,det)*rx/len;
    xy[1]=copysignf(1,det)*ry/len;
    return 1;
}

// Windows native_light.inc uses distinct day/night orbits for Newb Classic.
static float orbit(float v[3],float yaw,float tilt,int classic,float moon){
    int night=v[1]<0;
    if(classic){
        if(night) for(int i=0;i<3;i++) v[i]=-v[i];
        tilt+=(night?-28.f:31.f)*.01745329252f;
        yaw+=(night?17.f:15.f)*.01745329252f;
    }
    float x=v[0], y=v[1]*cosf(tilt)-v[2]*sinf(tilt), z=v[1]*sinf(tilt)+v[2]*cosf(tilt);
    v[0]=x*cosf(yaw)-z*sinf(yaw); v[1]=y; v[2]=z*cosf(yaw)+x*sinf(yaw);
    float t=fminf(1,fmaxf(0,((classic?y:fabsf(y))-.002f)/.158f));
    if(!classic){
        night=y<0;
        if(night) for(int i=0;i<3;i++) v[i]=-v[i];
    }
    if(v[1]<.17f){
        v[1]=.17f;
        if(classic){
            float len=hypotf(hypotf(v[0],v[2]),v[1]);
            for(int i=0;i<3;i++) v[i]/=len;
        }else{
            float scale=sqrtf(1-.17f*.17f)/fmaxf(1e-8f,hypotf(v[0],v[2]));
            v[0]*=scale; v[2]*=scale;
        }
    }
    return t*t*(3-2*t)*(night?.6f*moon:1);
}
