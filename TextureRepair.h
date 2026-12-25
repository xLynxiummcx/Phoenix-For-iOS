#pragma once
#include <stdint.h>
#include <string.h>
#include <stdio.h>

// RenderDragon v26, little endian. Work on a disposable copy only.
typedef void (*PhoenixDigest)(const void *,uint32_t,unsigned char *);
static inline uint32_t px32(const unsigned char *p){
    uint32_t x;
    memcpy(&x,p,4);
    return x;
}

// Verify the length-prefixed material binding as well as both Metal arguments.
// Limit the search to the header preceding the first program.
static inline int pxSlot(const unsigned char *data,size_t header,const char *src,
                         const unsigned char *name){
    unsigned n=*name;
    if(n<=2 || n>64 || memcmp(name+1,"s_",2)) return -1;
    for(unsigned i=3;i<=n;i++){
        unsigned c=name[i];
        if(!(c=='_' || (c>='a' && c<='z') || (c>='A' && c<='Z') || (c>='0' && c<='9'))) return -1;
    }
    char pattern[112];
    snprintf(pattern,sizeof pattern," %.*s [[texture(",(int)n,(const char *)name+1);
    const char *p=strstr(src,pattern);
    if(!p || strstr(p+1,pattern)) return -1;
    p+=strlen(pattern);
    unsigned slot=0;
    if(*p<'0'||*p>'9') return -1;
    while(*p>='0' && *p<='9'){
        slot=10*slot+(*p++-'0');
        if(slot>15) return -1;
    }
    if(strncmp(p,")]]",3)) return -1;
    snprintf(pattern,sizeof pattern," %.*sSampler [[sampler(%u)]]",(int)n,(const char *)name+1,slot);
    if(!strstr(src,pattern)){
        // Texture reads and dimension queries do not require a sampler.
        snprintf(pattern,sizeof pattern," %.*sSampler [[sampler(",(int)n,(const char *)name+1);
        if(strstr(src,pattern)) return -1;
        snprintf(pattern,sizeof pattern,"%.*s.",(int)n,(const char *)name+1);
        const char *use=src;
        int found=0;
        while((use=strstr(use,pattern))){
            use+=n+1;
            if(strncmp(use,"read(",5) && strncmp(use,"get_",4)) return -1;
            found=1;
        }
        if(!found) return -1;
    }
    for(size_t k=67;k+n+4<=header;k++){
        if(px32(data+k)==n-2 && !memcmp(data+k+4,name+3,n-2))
            return data[k+n+2]==slot && !data[k+n+3] ? (int)slot : -1;
    }
    return -1;
}

// A shader is atomic. Never change a subset of its bindings on a mismatch.
static inline int pxShader(unsigned char *data,size_t header,unsigned char *block,
                           uint32_t size,PhoenixDigest digest){
    unsigned char *end=block+size,*pos=block+10;
    unsigned count=block[8]+256u*block[9],active=0;
    unsigned char *names[16];
    unsigned stage=block[0]=='F'?16:0;
    int slots[16];
    for(unsigned i=0;i<count;i++){
        if(pos>=end || (size_t)(end-pos)<7u+*pos) return 0;
        unsigned char *name=pos;
        pos+=1+*pos;
        if(*name>2 && !memcmp(name+1,"s_",2) && (pos[2]!=255 || pos[3]!=255)){
            if(active==16 || pos[0]!=stage || pos[1] || px32(pos+2)) return 0;
            names[active++]=name;
        }
        pos+=6;
    }
    if(!active || end-pos<5 || px32(pos)>=(size_t)(end-pos)-4) return 0;
    const char *src=(const char *)pos+4;
    if(src[px32(pos)] || memchr(src,0,px32(pos)) || !strstr(src,"#include <metal_stdlib>")) return 0;
    const char *entry=block[0]=='F' ? "fragment " : "vertex ";
    if(!strstr(src,entry)) return 0;
    unsigned declared=0,used=0;
    for(const char *p=src;(p=strstr(p,"[[texture("));p+=10) declared++;
    if(declared!=active) return 0;
    for(unsigned j=0;j<active;j++){
        int slot=pxSlot(data,header,src,names[j]);
        if(slot<0 || (used&(1u<<slot))) return 0;
        used|=1u<<slot;
        slots[j]=slot;
    }
    // Do not rewrite a single texture already pointing at slot zero.
    if(used==1) return 0;
    for(unsigned j=0;j<active;j++){
        unsigned char *record=names[j]+1+*names[j];
        record[0]=(unsigned char)(stage|1);
        record[2]=(unsigned char)slots[j];
    }
    unsigned char hash[32];
    digest(block,size,hash);
    memcpy(block-12,hash,8);
    return (int)active;
}

static inline int phoenixRepairTextures(unsigned char *data,size_t length,PhoenixDigest digest){
    static const unsigned char magic[8]={0x1a,0xda,0x11,0x0a};
    if(!data || !digest || length<80 || length>UINT32_MAX ||
       memcmp(data,magic,8) || memcmp(data+length-8,magic,8) ||
       px32(data+8)!=39 || memcmp(data+12,"RenderDragon.CompiledMaterialDefinition",39) ||
       px32(data+51)!=26 || memcmp(data+59,"ENON",4)) return 0;
    size_t header=0;
    int changed=0;
    for(size_t start=79;start+14<=length-8;start++){
        if((data[start]!='F' && data[start]!='V') || memcmp(data+start+1,"SH\5",3)) continue;
        uint32_t size=px32(data+start-4);
        if(size<14 || size>length-8-start) continue;
        if(!header) header=start-12;
        changed+=pxShader(data,header,data+start,size,digest);
        start+=size-1;
    }
    return changed;
}
