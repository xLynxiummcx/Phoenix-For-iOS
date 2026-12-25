#pragma once
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <math.h>

typedef struct { double x,y,w,h; } CBViewport;
typedef struct { unsigned x,y,w,h; } CBRegion;

static inline bool cbSameViewport(CBViewport a, CBViewport b) {
    return a.x==b.x && a.y==b.y && a.w==b.w && a.h==b.h;
}
static inline CBRegion cbRegion(CBViewport v, unsigned w, unsigned h) {
    double r=v.x+v.w, b=v.y+v.h;
    if (!(v.x>=0 && v.y>=0 && v.w>0 && v.h>0 && r<=w && b<=h && r>v.x && b>v.y))
        return (CBRegion){0,0,w,h};
    unsigned x=(unsigned)v.x, y=(unsigned)v.y;
    return (CBRegion){x,y,(unsigned)ceil(r)-x,(unsigned)ceil(b)-y};
}
static inline bool cbFlip(int mode, bool color, bool depth, bool sky, bool planes) {
    return color && (mode==2 || (mode==1 && !depth && !sky && !planes));
}
static inline int cbReadMode(FILE *f) {
    if (!f) return 1;
    char line[512];
    bool section=false;
    while (fgets(line,sizeof(line),f)) {
        char *p=line,*out=line;
        if (!strncmp(p,"\xef\xbb\xbf",3)) p+=3;
        for (; *p && *p!=';' && *p!='#'; ++p) {
            if (*p==' ' || *p=='\t' || *p=='\r' || *p=='\n') continue;
            *out++=(*p>='A' && *p<='Z') ? *p+32 : *p;
        }
        *out=0;
        if (line[0]=='[') section=!strcmp(line,"[screenbuffer]");
        if (section && !strncmp(line,"flipy=",6))
            return (line[6]>='0' && line[6]<='2' && !line[7]) ? line[6]-'0' : 1;
    }
    return 1;
}
