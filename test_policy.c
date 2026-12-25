#include "CapturePolicy.h"
#include <assert.h>
static void check(const char *text, int mode) {
    FILE *file=fopen(".cache/policy-test.ini","w+");
    assert(file);
    fputs(text,file);
    rewind(file);
    assert(cbReadMode(file)==mode);
    fclose(file);
}
int main(void) {
    assert(cbReadMode(NULL)==1);
    check("",1);
    check("[other]\nFlipY=2\n",1);
    check("[ScreenBuffer]\nFlipY=0\n",0);
    check("[ScreenBuffer]\nFlipY=1\n",1);
    check("\xef\xbb\xbf[screenbuffer]\r\n FlipY = 2 ; all\r\n",2);
    check("[ScreenBuffer]\nFlipY=21",1);
    check("[ScreenBuffer]\nFlipY=broken",1);
    for (int m=0;m<3;m++) for (int mask=0;mask<16;mask++) {
        bool actual=cbFlip(m,mask&1,mask&2,mask&4,mask&8);
        assert(actual==((m==1 && mask==1) || (m==2 && (mask&1))));
    }
    CBViewport prev={0};
    for (unsigned x=4;x<=19;x+=15) {
        CBViewport v={x,8,32,24};
        assert(!cbSameViewport(prev,v) && cbSameViewport(v,v));
        CBRegion r=cbRegion(v,64,64);
        assert(r.w==32 && r.h==24 && r.x==x && r.y==8);
        assert((r.y+r.h-1)*64+r.x==31*64+x);
        prev=v;
    }
    CBRegion frac=cbRegion((CBViewport){4.5,8.5,32,24},64,64);
    assert(frac.x==4 && frac.y==8 && frac.w==33 && frac.h==25);
    CBViewport bad[]={{0},{-1,0,2,2},{1,1,64,64},{NAN,0,1,1},{0,0,64,64}};
    for (int i=0;i<5;i++) {
        CBRegion r=cbRegion(bad[i],64,64);
        assert(!r.x && !r.y && r.w==64 && r.h==64);
    }
    puts("PASS 48 shader/mode combinations, viewport bounds and INI parsing");
}

