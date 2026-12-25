#include <assert.h>
#include <stdio.h>
#include "Motion.h"
int main(void){
    assert(dsSmallerMap(2048)==1024 && dsSmallerMap(1024)==512);
    assert(dsSmallerMap(512)==256 && dsSmallerMap(257)==256);
    assert(!dsSmallerMap(256) && !dsSmallerMap(0));
    assert(dsSameFrame(10,10,.003));
    assert(!dsSameFrame(11,10,.003) && !dsSameFrame(0,0,.01) && !dsSameFrame(10,10,.3));
    assert(dsHoldMap(100,10,3,3,0,.04,false));
    assert(dsHoldMap(100,100,3,0,0,.04,false));
    assert(!dsHoldMap(100,10,3,3,0,.04,true));
    assert(!dsHoldMap(100,10,3,3,1,.04,false));
    assert(!dsHoldMap(100,10,3,3,0,.11,false));
    float center=0, world=0;
    for(int i=0;i<300;i++){
        float step=.09375f,travel=i<150?.012f:0;
        world+=travel;
        center=-dsGridShift(travel-center,step);
        assert(fabsf(remainderf(world+center,step))<.00001f);
        assert(dsTravel(0,(float)((i%53)-20)*16+.00001f)==0);
    }
    float origin[]={1,2,3,1};
    assert(dsValidOrigin(origin));
    origin[0]=NAN;
    assert(!dsValidOrigin(origin));
    int cases=0;
    for(int chunk=-50;chunk<=50;chunk++)
        for(int movement=-32;movement<=32;movement++){
            float before=-15.875f,delta=movement/16.f;
            float after=before+chunk*16-delta;
            assert(dsTravel(before,after)==delta);
            assert(fabsf((5-delta)+dsTravel(before,after)-5)<1e-5f);
            cases++;
        }
    printf("%d camera/section transitions passed\n",cases);
}
