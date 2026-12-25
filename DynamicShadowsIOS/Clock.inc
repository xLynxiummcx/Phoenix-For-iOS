#include "SunPath.h"
static char clockKey;
@interface DSClock : NSObject {
@public NSUInteger offset;
    BOOL fragment,classic;
    NSString *label;
}
@end
@implementation DSClock
@end
static BOOL namedClock(NSString *name){
    return name && [@[@"builtin_minecrafttimeofday",@"gametimeofday",@"minecrafttimeofday",@"timeofday"]
            containsObject:name.lowercaseString];
}

// Metal material records use byte offsets. Match the exact shader source,
// never a register number alone, since subpacks rearrange the constants.
static NSMutableDictionary *materials;
static NSString *body(NSString *source){
    NSRange r=[source rangeOfString:@"#include <metal_stdlib>"];
    return r.location==NSNotFound?source:[source substringFromIndex:r.location];
}
static void indexMaterial(NSString *path){
    NSData *data=[NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL];
    const unsigned char *p=data.bytes;
    NSUInteger n=data.length;
    for(NSUInteger i=0;i+14<n;i++){
        if((p[i]!='V' && p[i]!='F') || memcmp(p+i+1,"SH\5",3)) continue;
        unsigned count=p[i+8]+256*p[i+9];
        if(!count || count>512) continue;
        NSUInteger k=i+10,offset=NSNotFound;
        BOOL valid=YES;
        for(unsigned j=0;j<count;j++){
            if(k>=n){valid=NO;break;}
            unsigned len=p[k++];
            if(!len || k+len+6>n){valid=NO;break;}
            unsigned type=p[k+len]&15,slot=p[k+len+2]+256*p[k+len+3];
            if(type==2 && !(slot%16) && namedClock([[NSString alloc] initWithBytes:p+k length:len encoding:NSUTF8StringEncoding])){
                if(offset!=NSNotFound){valid=NO;break;}
                offset=slot;
            }
            k+=len+6;
        }
        if(!valid || offset==NSNotFound || k+4>n) continue;
        uint32_t size; memcpy(&size,p+k,4); k+=4;
        if(!size || size>n-k || size>1024*1024) continue;
        NSString *src=[[NSString alloc] initWithBytes:p+k length:size encoding:NSUTF8StringEncoding];
        if(![src containsString:@"#include <metal_stdlib>"]) continue;
        NSString *key=body(src);
        NSNumber *old=materials[key];
        materials[key]=old && old.unsignedIntegerValue!=offset?@(NSNotFound):@(offset);
        i=k+size-1;
    }
}
static void indexClocks(void){
    materials=[NSMutableDictionary dictionary];
    NSString *base=[NSHomeDirectory() stringByAppendingPathComponent:@"Documents/games/com.mojang"];
    for(NSString *folder in @[@"resource_packs",@"development_resource_packs"]){
        NSString *dir=[base stringByAppendingPathComponent:folder];
        NSDirectoryEnumerator *files=[NSFileManager.defaultManager enumeratorAtPath:dir];
        for(NSString *file in files){
            if(files.level>6){[files skipDescendants];continue;}
            if([@[@"Sky.material.bin",@"SunMoon.material.bin",@"RenderChunk.material.bin"] containsObject:file.lastPathComponent])
                @autoreleasepool {indexMaterial([dir stringByAppendingPathComponent:file]);}
        }
    }
    for(NSString *name in @[@"Sky",@"SunMoon",@"RenderChunk"])
        indexMaterial([NSBundle.mainBundle.bundlePath stringByAppendingFormat:@"/data/renderer/materials/%@.material.bin",name]);
    report([NSString stringWithFormat:@"Indexed %lu Metal clock layouts",(unsigned long)materials.count]);
}

// Trace scalar copies of the x lane through fract, a turn-to-radians
// multiply or fma, and sin/cos. A lone unwrapped sine may be waving grass.
static BOOL tracedClock(NSString *source,NSString *field){
    if(!source.length || ![source containsString:@"6.28318"] ||
       [field isEqual:@"SubPixelOffset"] || [field isEqual:@"ViewPositionAndTime"]) return NO;
    NSString *seed=[NSString stringWithFormat:@"_mtl_u.%@.x",field];
    if(![source containsString:seed]) return NO;
    NSMutableDictionary *vars=[@{seed:@1} mutableCopy];
    NSRegularExpression *tokens=[NSRegularExpression regularExpressionWithPattern:@"_mtl_u\\.\\w+\\.x|\\b[A-Za-z_]\\w*\\b" options:0 error:NULL];
    unsigned uses=0;
    for(NSString *line in [source componentsSeparatedByString:@";"]){
        NSArray *parts=[line componentsSeparatedByString:@" = "];
        NSString *rhs=parts.lastObject;
        unsigned flags=0;
        for(NSTextCheckingResult *m in [tokens matchesInString:rhs options:0 range:NSMakeRange(0,rhs.length)])
            flags|=[vars[[rhs substringWithRange:m.range]] unsignedIntValue];
        if(flags){
            if([rhs containsString:@"fract("]) flags|=2;
            if([rhs containsString:@"6.28318"] && ([rhs containsString:@"*"] || [rhs containsString:@"fma("])) flags|=4;
            if(flags&4){
                if([rhs containsString:@"sin("] || [rhs containsString:@"sincos("]) uses|=1;
                if([rhs containsString:@"cos("]) uses|=2;
                if(uses && (flags&2)) uses|=4;
            }
        }
        if(parts.count==2){
            NSString *dst=[[(NSString *)parts.firstObject componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lastObject];
            if([rhs containsString:@"sin("] || [rhs containsString:@"cos("]) flags=0;
            if(dst.length) vars[dst]=@(flags);
        }
    }
    return uses>=3;
}
static DSClock *clockLayout(NSArray<MTLArgument *> *args,NSString *src,BOOL fragment){
    NSNumber *indexed=src?materials[body(src)]:nil;
    NSUInteger best=NSNotFound;
    int rank=0;
    for(MTLArgument *a in args){
        if(!a.active || a.type!=MTLArgumentTypeBuffer || a.index!=0 || a.bufferDataType!=MTLDataTypeStruct) continue;
        for(MTLStructMember *m in a.bufferStructType.members){
            if(m.offset%16 || m.offset+4>a.bufferDataSize || m.dataType<MTLDataTypeFloat || m.dataType>MTLDataTypeFloat4) continue;
            int r=namedClock(m.name)?3:(indexed && indexed.unsignedIntegerValue==m.offset)?2:tracedClock(src,m.name)?1:0;
            if(!r || r<rank) continue;
            best=(r==rank && m.offset!=best)?NSNotFound:m.offset;
            rank=r;
        }
    }
    if(!rank && indexed){best=indexed.unsignedIntegerValue;rank=2;}
    if(best==NSNotFound) return nil;
    DSClock *c=[DSClock new]; c->offset=best; c->fragment=fragment;
    c->classic=!fragment && (best==23*16 || best==24*16) && [src containsString:@"16384"] &&
        [src containsString:@"4096"] && [src containsString:@"256"] && [src containsString:@"6.28318"];
    c->label=[NSString stringWithFormat:@"%@ %@ byte %lu",c->classic?@"Newb":fragment?@"fragment":@"vertex",
        rank==3?@"named":rank==2?@"material":@"inferred",(unsigned long)best];
    return c;
}
static double nowSeconds(void){return NSProcessInfo.processInfo.systemUptime;}
static float phaseValue;
static BOOL phaseClassic;
static double phaseTime;
static void publishClock(DSClock *c,float phase,double timestamp){
    if(!(phase>=0 && phase<=1)) return;
    @synchronized(config){
        if(timestamp<phaseTime || (phaseClassic && !c->classic && timestamp-phaseTime<.25)) return;
        phaseTime=timestamp; phaseValue=phase; phaseClassic=c->classic;
        static double logged;
        if(timestamp-logged>15){
            logged=timestamp;
            report([NSString stringWithFormat:@"Clock %@ phase %.6f",c->label,phase]);
        }
    }
}

