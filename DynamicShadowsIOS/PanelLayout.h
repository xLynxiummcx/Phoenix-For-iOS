#pragma once
#include <math.h>

typedef struct { double x,y,scale,height; } DSPanelLayout;
static DSPanelLayout panelLayout(double w,double h,int corner,double gap,double scale){
    // Keep the header and action bar visible, scroll only the settings.
    scale=fmin(scale,fmin(w*.92/324,h*.94/205));
    scale=fmin(scale,sqrt(.42*w*h/(324*205)));
    double height=floor(fmin(360,fmin(h*.94/scale,.42*w*h/(324*scale*scale))));
    double width=324*scale,tall=height*scale;
    double x=fmin(w/2,gap+width/2),y=fmin(h/2,gap+tall/2);
    return (DSPanelLayout){(corner&1)?w-x:x,(corner&2)?h-y:y,scale,height};
}
