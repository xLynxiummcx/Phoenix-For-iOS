#include "SunPath.h"
#include <assert.h>

int main(void){
    float d[2];
    assert(!phaseDirection(-1,d) && !phaseDirection(1.01f,d) && !phaseDirection(NAN,d));
    SkyCapture sky={0};
    assert(!skyDirection(&sky,d));
    for(int i=0;i<24;i++){
        float angle=i*6.28318530718f/24;
        float x=-sinf(angle),y=cosf(angle);
        assert(phaseDirection(i/24.f,d));
        assert(fabsf(d[0]-x)<.0001f && fabsf(d[1]-y)<.0001f);
        for(int moon=0;moon<=1;moon++){
            float scale=moon?-100:100,uv=moon?.25f:1;
            SkyVertex a={scale*x,scale*y,-2,1,0,0};
            SkyVertex b={scale*x+y,scale*y-x,-2,1,uv,0};
            SkyVertex c={scale*x,scale*y,2,1,0,uv};
            sky=(SkyCapture){.count=4,.points={a,a,b,c}};
            for(int reverse=0;reverse<=1;reverse++){
                assert(skyDirection(&sky,d));
                assert(fabsf(d[0]-x)<.0001f && fabsf(d[1]-y)<.0001f);
                sky.points[2]=c;
                sky.points[3]=b;
            }
            // A rotated camera with clip X=2*Z, Y=3*Y, W=-X.
            SkyCapture disc={.count=3,.camera={[3]=-1,[5]=3,[8]=2}};
            float cy=3*y*scale,cw=-x*scale;
            disc.points[0]=(SkyVertex){-1,cy-1,0,cw,0,0};
            disc.points[1]=(SkyVertex){1,cy+1,0,cw,uv,uv};
            disc.points[2]=(SkyVertex){1,cy-1,0,cw,uv,0};
            assert(projectedDirection(&disc,d));
            assert(fabsf(d[0]-x)<.0001f && fabsf(d[1]-y)<.0001f);
            disc.camera[3]=0;
            assert(!projectedDirection(&disc,d));
        }
    }
    sky.count=17;
    assert(!skyDirection(&sky,d));
    float noon[]={0,1,0}, midnight[]={0,-1,0}, horizon[]={1,0,0};
    assert(orbit(noon,0,0,1,1)==1 && fabsf(noon[1]-cosf(.541052f))<.0001f && noon[2]>0);
    assert(orbit(midnight,0,0,1,1)==.6f && midnight[2]<0);
    assert(orbit(horizon,0,0,0,1)==0 && horizon[1]==.17f);
    sky.count=3;
    sky.points[2]=sky.points[0];
    assert(!skyDirection(&sky,d));
}
