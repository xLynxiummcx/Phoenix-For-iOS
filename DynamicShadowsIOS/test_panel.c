#include "PanelLayout.h"
#include <assert.h>
#include <stdio.h>

int main(void){
    double screens[][2]={{320,548},{568,300},{667,355},{724,354},{390,730},
                         {760,369},{820,405},{1024,724},{768,980},{320,300}};
    int tests=0;
    for(int i=0;i<10;i++) for(int corner=0;corner<4;corner++)
    for(int gap=0;gap<=48;gap++) for(int size=80;size<=140;size+=5){
        double w=screens[i][0],h=screens[i][1];
        DSPanelLayout p=panelLayout(w,h,corner,gap,size/100.);
        double width=324*p.scale,height=p.height*p.scale;
        assert(width*height<=.420001*w*h && p.height>=204 && p.height<=360);
        assert(p.x-width/2>=-.001 && p.x+width/2<=w+.001);
        assert(p.y-height/2>=-.001 && p.y+height/2<=h+.001);
        assert((corner&1)?p.x>=w/2:p.x<=w/2);
        assert((corner&2)?p.y>=h/2:p.y<=h/2);
        tests++;
    }
    printf("%d panel layout checks passed\n",tests);
}
