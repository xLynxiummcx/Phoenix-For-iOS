#include "Camera.h"
#include <stdio.h>
#include <assert.h>
int main(void) {
    unsigned last=0,updates=0;
    for(unsigned tick=1;tick<=64;tick++){
        assert(cbSkyDue(tick,last,0)==((tick-1)%8==0));
        if(cbSkyDue(tick,last,0)){ last=tick; updates++; }
        assert(!cbSkyDue(tick,last,0));
    }
    assert(updates==8 && !cbSkyDue(65,last,90) && cbSkyDue(90,last,90));
    CBPlanes value={0.05f,512};
    float p[16]={0};
    assert(!cbCamera(p,&value) && value.farZ==512);
    p[15]=1;
    assert(!cbCamera(p,&value));
    p[15]=0;
    for(int sign=-1; sign<=1; sign+=2) for(int reversed=0; reversed<2; ++reversed)
    for(int j=0;j<3;j++) {
        float n=(float[]){.05f,.125f,.5f}[j];
        float f=(float[]){512,768,128}[j];
        p[11]=(float)sign;
        p[10]=sign*(reversed ? -n : f)/(f-n);
        p[14]=(reversed ? 1 : -1)*f*n/(f-n);
        assert(cbCamera(p,&value));
        assert(fabsf(value.nearZ-n)<.0001f && fabsf(value.farZ/f-1)<.001f);
    }
    p[10]=p[11]=1; p[14]=-.05f;
    assert(cbCamera(p,&value) && value.farZ==1e7f);
    p[10]=NAN;
    assert(!cbCamera(p,&value));
    CBPlanes win={.125f,768};
    float out[6]={1,2,3,4,5,6};
    cbWriteValue(out+1,16,CBPair,win,-1,128);
    assert(out[0]==1 && out[1]==win.nearZ && out[2]==768 && !out[3] && !out[4] && out[5]==6);
    cbWriteValue(out,4,CBNear,win,-1,128);
    cbWriteValue(out+1,4,CBFar,win,-1,128);
    assert(out[0]==win.nearZ && out[1]==win.farZ && out[2]==768);
    for(int i=-1;i<6;i++){
        cbWriteValue(out,16,CBFace,win,i,256);
        assert(out[0]==i && out[1]==(i<0?0:256) && out[2]==0 && out[3]==0);
    }
    assert(cbSide(7,128)==128 && cbSide(8,128)==8 && cbSide(1024,128)==1024);
    assert(cbSide(1025,128)==128 && cbSide(13.25f,128)==128 && cbSide(NAN,128)==128);
    puts("PASS camera projection, reversed Z, handedness, plane packing, face controls and size checks");
}
