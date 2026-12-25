#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <objc/runtime.h>
#import <simd/simd.h>
#include "Embedded.h"
#include "Bridge.h"
#include "Celestial.h"
#include "Motion.h"
#include "Terrain.h"

typedef id<MTLDevice> Device;
typedef id<MTLCommandBuffer> Command;
typedef id<MTLRenderCommandEncoder> Encoder;
typedef id<MTLRenderPipelineState> Pipeline;
typedef id<MTLBuffer> Buffer;
typedef MTLRenderPipelineDescriptor *Desc;
typedef NSError *__autoreleasing *Error;
typedef MTLRenderPipelineReflection *__autoreleasing *Reflection;
typedef vector_float4 V;
typedef struct { V center,right,up,light,tint,fade,eye; } Params;
static NSString *logPath;
static void report(NSString *s) {
    @synchronized(logPath) {
        FILE *f=fopen(logPath.fileSystemRepresentation,"a");
        if(f){fprintf(f,"%s\n",s.UTF8String); fclose(f);}
    }
}
static NSMutableDictionary *config;
static float setting(NSString *name,float lo,float hi) {
    return fminf(hi,fmaxf(lo,[config[name] floatValue]));
}
static void parse(NSString *text) {
    for(NSString *line in [text componentsSeparatedByString:@"\n"]){
        char key[64]; float x;
        if(sscanf(line.UTF8String," %63[a-z_] = %f",key,&x)==2 && isfinite(x))
            config[@(key)]=@(x);
    }
}
static _Atomic(BOOL) shadowsEnabled,cycleEnabled;
static double lastTerrain,lastReceiver;
static double lastFailure;
static NSString *failureReason;
static void shadowFailure(NSString *reason,NSString *detail){
    @synchronized(config){
        double now=NSProcessInfo.processInfo.systemUptime;
        if(![failureReason isEqual:reason] || now-lastFailure>2)
            report([NSString stringWithFormat:@"%@ %@",reason,detail ?: @""]);
        failureReason=reason;
        lastFailure=now;
    }
}
static id<MTLDepthStencilState> depthState,overlayDepth;
static NSArray *shader;
static char sourceKey, pipelineKey;
static Encoder (*render)(Command,SEL,MTLRenderPassDescriptor *);
#define OWN __attribute__((ns_returns_retained))
static id<MTLLibrary> (*library)(Device,SEL,NSString *,MTLCompileOptions *,Error) OWN;
typedef id<MTLFunction> (*DSNewFunction)(id<MTLLibrary>,SEL,NSString *) OWN;
static Pipeline (*compile)(Device,SEL,Desc,MTLPipelineOption,Reflection,Error) OWN;
static SEL compileSel;
#ifndef CB_MERGED
static IMP hook(Class c,SEL s,IMP imp){
    Method m=class_getInstanceMethod(c,s);
    IMP old=method_getImplementation(m);
    class_replaceMethod(c,s,imp,method_getTypeEncoding(m));
    return old;
}
#endif
// A device can return different concrete libraries for different shader types.
// Capture each implementation before replacing it, including inherited methods.
static char captureVertexKey;
static void trackLibrary(Class cls){
    static char installed;
    SEL sel=@selector(newFunctionWithName:);
    @synchronized(config){
        if(objc_getAssociatedObject(cls,&installed)) return;
        Method m=class_getInstanceMethod(cls,sel);
        if(!m){report(@"Metal library missing newFunctionWithName:");return;}
        DSNewFunction original=(DSNewFunction)method_getImplementation(m);
        IMP wrapper=imp_implementationWithBlock(^id<MTLFunction> OWN (id<MTLLibrary> lib,NSString *name){
            id fn=original(lib,sel,name);
            NSString *src=objc_getAssociatedObject(lib,&sourceKey);
            if(fn && src && [name isEqual:@"xlatMtlMain"])
                objc_setAssociatedObject(fn,&sourceKey,src,OBJC_ASSOCIATION_RETAIN);
            if(fn && [name isEqual:@"xlatMtlMain"]){
                id capture=objc_getAssociatedObject(lib,&captureVertexKey);
                if(capture) objc_setAssociatedObject(fn,&captureVertexKey,capture,OBJC_ASSOCIATION_RETAIN);
            }
            return fn;
        });
        if(!wrapper){report(@"Metal function tracking unavailable");return;}
        class_replaceMethod(cls,sel,wrapper,method_getTypeEncoding(m));
        objc_setAssociatedObject(cls,&installed,@YES,OBJC_ASSOCIATION_RETAIN);
        report([@"Tracking Metal library " stringByAppendingString:NSStringFromClass(cls)]);
    }
}
void CBRememberSkyVertex(id<MTLLibrary> lib,id<MTLFunction> capture){
    trackLibrary(object_getClass(lib));
    objc_setAssociatedObject(lib,&captureVertexKey,capture,OBJC_ASSOCIATION_RETAIN);
}
id<MTLFunction> CBSkyVertex(id<MTLFunction> camera){
    return objc_getAssociatedObject(camera,&captureVertexKey);
}
void DSRemember(id<MTLLibrary> lib,NSString *src){
    if(lib && [src containsString:@"RenderChunkFogAlpha"] && [src containsString:@"vertex "]){
        static dispatch_once_t seen;
        dispatch_once(&seen,^{report([NSString stringWithFormat:@"Chunk vertex source captured (%@)",NSStringFromClass(object_getClass(lib))]);});
    }
    if(lib && ([src containsString:@"RenderChunkFogAlpha"] || [src containsString:@"s_MatTexture [["] ||
               [src containsString:@"float3 v_worldPos [[user("] || [src containsString:@"6.28318"] || [src rangeOfString:@"TimeOfDay" options:NSCaseInsensitiveSearch].location!=NSNotFound ||
               [src containsString:@"s_SunMoonTexture.sample("] ||
               [src containsString:@"out._entryPointOutput_v_worldPos ="] ||
               [src containsString:@"s_LightMapTexture.sample("] ||
               [src containsString:@"fragment xlatMtlMain_out xlatMtlMain()"] ||
               ([src containsString:@"s_MatTexture.sample("] && [src containsString:@"discard_fragment"]))){
        trackLibrary(object_getClass(lib));
        objc_setAssociatedObject(lib,&sourceKey,src,OBJC_ASSOCIATION_COPY);
    }
}
#ifndef CB_MERGED
static id<MTLLibrary> OWN capture(Device d,SEL s,NSString *src,MTLCompileOptions *opts,Error e){
    id lib=library(d,s,src,opts,e);
    DSRemember(lib,src);
    return lib;
}
#endif
@interface DSTerrain : NSObject {
@public Pipeline caster,receiver;
    NSIndexSet *streams;
    NSUInteger lightOffset,eyeOffset,modelOffset,mapSlot;
    BOOL colorPass,overlay;
    BOOL instanced;
    NSUInteger instanceIndex[3],instanceOffset[3],instanceStride[3];
    BOOL cutout;
}
@end
@implementation DSTerrain
@end

static NSString *swap(NSString *src,NSString *a,NSString *b){
    return [src stringByReplacingOccurrencesOfString:a withString:b];
}
static id<MTLFunction> variant(Device d,NSString *src){
    NSError *err=nil;
    id<MTLLibrary> lib=library(d,@selector(newLibraryWithSource:options:error:),src,nil,&err);
    if(!lib) report(err.localizedDescription);
    return [lib newFunctionWithName:@"xlatMtlMain"];
}
#include "Clock.inc"
static char skyKey,cameraKey;
typedef struct { NSUInteger combined,view,proj; } DSCamera;
static void registerCamera(Pipeline p,NSArray<MTLArgument *> *args,NSString *vs){
    if(!dsTerrainVertex(vs.UTF8String)) return;
    DSCamera c={NSNotFound,NSNotFound,NSNotFound};
    for(MTLArgument *a in args){
        if(!a.active || a.type!=MTLArgumentTypeBuffer || a.index!=0 || a.bufferDataType!=MTLDataTypeStruct) continue;
        for(MTLStructMember *m in a.bufferStructType.members){
            if(m.dataType!=MTLDataTypeFloat4x4 || m.offset+64>a.bufferDataSize) continue;
            if([m.name isEqual:@"u_viewProj"] && [vs containsString:@"_mtl_u.u_viewProj"]) c.combined=m.offset;
            if([m.name isEqual:@"u_view"]) c.view=m.offset;
            if([m.name isEqual:@"u_proj"]) c.proj=m.offset;
        }
    }
    if(c.combined!=NSNotFound || (c.view!=NSNotFound && c.proj!=NSNotFound))
        objc_setAssociatedObject(p,&cameraKey,[NSData dataWithBytes:&c length:sizeof(c)],OBJC_ASSOCIATION_RETAIN);
}
static vector_float3 lastSun;
static double lastSkyTime;
static vector_float3 skyOrFallback(vector_float3 fallback,BOOL *classic){
    @synchronized(config){
        float xy[2];
        if(phaseTime>0 && nowSeconds()-phaseTime<.5 && phaseDirection(phaseValue,xy)){
            *classic=phaseClassic;
            return (vector_float3){xy[0],xy[1],0};
        }
        if(lastSkyTime>0 && NSProcessInfo.processInfo.systemUptime-lastSkyTime<3)
            return lastSun;
        return fallback;
    }
}
static void prepareSky(Device d,Desc desc,Pipeline original,NSString *v){
    BOOL projected=![v containsString:@"out._entryPointOutput_v_worldPos ="] ||
        (![v containsString:@"float3 _entryPointOutput_v_worldPos"] && [v containsString:@"_mtl_u.u_viewProj"]);
    if(![v containsString:@"out._entryPointOutput_v_texcoord0 ="] ||
       ![v containsString:@"[[buffer(0)]])"] || [v containsString:@"[[buffer(8)]]"]) return;
    for(int i=0;i<31;i++){
        MTLVertexAttributeDescriptor *attr=desc.vertexDescriptor.attributes[i];
        if(attr.format && attr.bufferIndex==8) return;
    }
    v=swap(v,@"using namespace metal;",@"using namespace metal;\n"
        "struct DSSky { atomic_uint count; float4 data[32]; float4x4 camera; };\n");
    v=swap(v,@"[[buffer(0)]])",@"[[buffer(0)]], device DSSky& dsSky [[buffer(8)]])");
    v=swap(v,@"return out;",@"uint dsIndex=atomic_fetch_add_explicit(&dsSky.count,1u,memory_order_relaxed);\n"
        "if(dsIndex<16u){dsSky.data[2u*dsIndex]=float4(out._entryPointOutput_v_worldPos,1.0);"
        "dsSky.data[2u*dsIndex+1u]=float4(out._entryPointOutput_v_texcoord0,0.0,0.0);} return out;");
    if(projected){
        NSString *clip=@"out.gl_Position;";
        if([v containsString:@"_mtl_u.u_viewProj"])
            clip=@"out.gl_Position; if(dsIndex==0u) dsSky.camera=_mtl_u.u_viewProj;";
        else if([v containsString:@"_mtl_u.u_view "] && [v containsString:@"_mtl_u.u_proj "])
            clip=@"out.gl_Position; if(dsIndex==0u) dsSky.camera=_mtl_u.u_proj*_mtl_u.u_view;";
        v=swap(v,@"float4(out._entryPointOutput_v_worldPos,1.0);",clip);
    }
    Desc modified=[desc copy];
    modified.vertexFunction=variant(d,v);
    if(!modified.vertexFunction) return;
    NSError *err=nil;
    Pipeline sky=compile(d,compileSel,modified,0,NULL,&err);
    if(!sky){report(err.localizedDescription);return;}
    objc_setAssociatedObject(original,&skyKey,@[sky,@(projected)],OBJC_ASSOCIATION_RETAIN);
    report(projected?@"Projected SunMoon pipeline ready":@"SunMoon pipeline ready");
}
static NSUInteger uniformOffset(NSArray<MTLArgument *> *args,NSString *name,NSUInteger size){
    for(MTLArgument *a in args){
        if(!a.active || a.type!=MTLArgumentTypeBuffer || a.index || a.bufferDataType!=MTLDataTypeStruct) continue;
        for(MTLStructMember *m in a.bufferStructType.members)
            if([m.name isEqual:name] && m.offset+size<=a.bufferDataSize) return m.offset;
    }
    return NSNotFound;
}
static void prepare(Device d,Desc desc,Pipeline original,MTLRenderPipelineReflection *info){
    NSString *v=objc_getAssociatedObject(desc.vertexFunction,&sourceKey);
    NSString *f=desc.fragmentFunction?objc_getAssociatedObject(desc.fragmentFunction,&sourceKey):nil;
    if([f containsString:@"s_SunMoonTexture.sample("]){
        prepareSky(d,desc,original,v);
        return;
    }
    if(!desc.vertexDescriptor || !dsTerrainVertex(v.UTF8String)){
        if([v containsString:@"RenderChunkFogAlpha"]){
            static dispatch_once_t skipped;
            dispatch_once(&skipped,^{report([NSString stringWithFormat:@"Chunk vertex skipped descriptor=%d",desc.vertexDescriptor!=nil]);});
        }
        return;
    }
    if([f containsString:@"s_SceneDepthBuffer"] || [f containsString:@"s_SkyCube"] ||
       [f containsString:@"s_ScreenBuffer"]) return;
    MTLRenderPipelineColorAttachmentDescriptor *color=desc.colorAttachments[0];
    BOOL depthOnly=!desc.fragmentFunction || !color.writeMask || !color.pixelFormat ||
                   [f containsString:@"fragment xlatMtlMain_out xlatMtlMain()"];
    BOOL replaceColor=color.sourceRGBBlendFactor==MTLBlendFactorOne &&
                      color.destinationRGBBlendFactor==MTLBlendFactorZero &&
                      color.rgbBlendOperation==MTLBlendOperationAdd;
    if(!depthOnly && color.blendingEnabled && !replaceColor) return;
    DSInterface layout=dsInterface(v.UTF8String,f.UTF8String);
    BOOL lit=!depthOnly && layout.slot!=0;
    if(!depthOnly && !lit){
        static dispatch_once_t skipped[2];
        dispatch_once(&skipped[f!=nil],^{report(f?@"Unsupported terrain fragment layout":@"Terrain fragment source missing");});
        return;
    }
    NSString *header=[@"using namespace metal;\n" stringByAppendingString:shader[0]];
    NSString *overlayVertex=nil;
    BOOL cutout=[f containsString:@"discard_fragment"] || [f containsString:@"s_SeasonsTexture"];
    if(dsModelVertex(v.UTF8String)){
        if(!lit) return;
        // The replay encoder only has vertex buffers. Strip pack texture reads
        // from the caster and use the same model position for shadow lookup.
        NSString *world=@"(_mtl_u.u_model[0] * float4(in.a_position, 1.0)).xyz";
        overlayVertex=swap(v,@"struct xlatMtlMain_out\n{",
            [NSString stringWithFormat:@"struct xlatMtlMain_out\n{\n float3 dsWorld [[user(locn%d)]];",layout.location]);
        overlayVertex=swap(overlayVertex,@"return out;",[NSString stringWithFormat:@"out.dsWorld=%@; return out;",world]);
        NSRange entry=[v rangeOfString:@"vertex xlatMtlMain_out xlatMtlMain("];
        v=[NSString stringWithFormat:@"%@vertex float4 xlatMtlMain(xlatMtlMain_in in [[stage_in]], "
            "constant _Global& _mtl_u [[buffer(0)]]) { return float4(dsProject(%@,ds),1.0); }",
            [v substringToIndex:entry.location],world];
    }
    v=swap(v,@"using namespace metal;",header);
    v=swap(v,@"[[buffer(0)]])",@"[[buffer(0)]], constant DSParams& ds [[buffer(8)]])");
    v=swap(v,@"return out;",@"out.gl_Position=float4(dsProject(out._entryPointOutput_v_worldPos,ds),1.0); return out;");
    // Preserve the original material draw, including discard and atlas sampling.
    // Shade only fragments that match the depth already present in the scene.
    BOOL overlay=lit && (layout.model || layout.reuse || ![f containsString:@"LightWorldSpaceDirection"]);
    if(overlay && (!overlayDepth || desc.depthAttachmentPixelFormat==MTLPixelFormatInvalid ||
                   desc.colorAttachments[1].pixelFormat!=MTLPixelFormatInvalid)){
        static dispatch_once_t skipped;
        dispatch_once(&skipped,^{report([NSString stringWithFormat:@"Terrain overlay unavailable state=%d depth=%lu color1=%lu",
            overlayDepth!=nil,(unsigned long)desc.depthAttachmentPixelFormat,(unsigned long)desc.colorAttachments[1].pixelFormat]);});
        return;
    }
    if(lit){
        NSString *effect=shader[1];
        if(layout.model){
            NSString *fog=layout.fog?[NSString stringWithFormat:@"float4 v_fog [[user(locn%d)]];",layout.fogLocation]:@"";
            f=[NSString stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal;\n"
                "struct xlatMtlMain_in { float3 dsWorld [[user(locn%d)]]; float2 v_lightmapUV [[user(locn%d)]]; %@ };\n",layout.location,layout.lightLocation,fog];
        }else if(layout.reuse) effect=swap(effect,@"in.dsWorld",@"in.v_worldPos");
        else {
            f=swap(f,@"struct xlatMtlMain_in\n{",[NSString stringWithFormat:@"struct xlatMtlMain_in\n{\n float3 dsWorld [[user(locn%d)]];",layout.location]);
            if(![f containsString:@"dsWorld [[user"]) return;
        }
        if(layout.packedLight){
            effect=swap(effect,@"in.v_lightmapUV.x",@"in.v_texcoord0.z");
            effect=swap(effect,@"in.v_lightmapUV.y",@"in.v_texcoord0.w");
        }
        if(!layout.fog) effect=swap(effect,@"in.v_fog.w",@"0.0f");
        f=swap(f,@"using namespace metal;",header);
        NSString *args=@"in [[stage_in]], constant DSParams& ds [[buffer(29)]], depth2d<float> dsMap [[texture(15)]],";
        if(layout.slot==14) args=swap(args,@"texture(15)",@"texture(14)");
        if(overlay){
            NSRange main=layout.model?NSMakeRange(f.length,0):[f rangeOfString:@"fragment xlatMtlMain_out xlatMtlMain("];
            NSRange result=[effect rangeOfString:@"out.bgfx_FragData0.xyz="];
            if(main.location==NSNotFound || result.location==NSNotFound) return;
            NSString *prefix=[f substringToIndex:main.location];
            NSString *params=[args substringToIndex:args.length-1];
            f=[NSString stringWithFormat:@"%@fragment float4 xlatMtlMain(xlatMtlMain_in %@) %@return float4(ds.tint.xyz,saturate(amount)); }",
                prefix,params,[effect substringToIndex:result.location]];
        }else{
            f=swap(f,@"in [[stage_in]],",args);
            f=swap(f,@"return out;",[effect stringByAppendingString:@"\nreturn out;"]);
        }
    }
    if(![v containsString:@"ds [[buffer(8)]]"]) return;
    Desc a=[MTLRenderPipelineDescriptor new], b=[desc copy];
    if(overlayVertex){
        b.vertexFunction=variant(d,overlayVertex);
        if(!b.vertexFunction) return;
    }
    a.vertexDescriptor=desc.vertexDescriptor;
    a.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
    a.vertexFunction=variant(d,v);
    if(!a.vertexFunction) return;
    DSTerrain *t=[DSTerrain new];
    NSMutableIndexSet *indices=[NSMutableIndexSet indexSetWithIndex:0];
    // Ignore unused attributes left in the descriptor by a previous layout.
    for(int i=0;i<31;i++){
        if(![v containsString:[NSString stringWithFormat:@"[[attribute(%d)]]",i]]) continue;
        MTLVertexAttributeDescriptor *attr=a.vertexDescriptor.attributes[i];
        if(attr.format!=MTLVertexFormatInvalid) [indices addIndex:attr.bufferIndex];
    }
    if([indices containsIndex:8]) return;
    t->streams=indices;
    t->instanced=[v containsString:@"in.i_data1"];
    t->mapSlot=layout.slot;
    t->colorPass=lit;
    t->overlay=overlay;
    if(overlay){
        MTLRenderPipelineColorAttachmentDescriptor *target=b.colorAttachments[0];
        target.blendingEnabled=YES;
        target.rgbBlendOperation=MTLBlendOperationAdd;
        target.sourceRGBBlendFactor=MTLBlendFactorSourceAlpha;
        target.destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
        target.writeMask=color.writeMask & (MTLColorWriteMaskRed|MTLColorWriteMaskGreen|MTLColorWriteMaskBlue);
        b.alphaToCoverageEnabled=NO;
        b.alphaToOneEnabled=NO;
    }
    t->modelOffset=uniformOffset(info.vertexArguments,@"u_model",64);
    t->eyeOffset=uniformOffset(info.vertexArguments,@"ViewPositionAndTime",12);
    t->lightOffset=uniformOffset(info.fragmentArguments,@"LightWorldSpaceDirection",12);
    if(t->instanced) for(unsigned i=0;i<3;i++){
        MTLVertexAttributeDescriptor *attr=a.vertexDescriptor.attributes[4+i];
        if(attr.format!=MTLVertexFormatFloat4 || attr.bufferIndex>=31) continue;
        t->instanceIndex[i]=attr.bufferIndex;
        t->instanceOffset[i]=attr.offset+12;
        t->instanceStride[i]=a.vertexDescriptor.layouts[attr.bufferIndex].stride;
    }
    t->cutout=cutout;

    NSError *err=nil;
    t->caster=compile(d,compileSel,a,0,NULL,&err);
    if(!t->caster){report(err.localizedDescription);return;}
    if(lit){
        b.fragmentFunction=variant(d,f);
        if(b.fragmentFunction) t->receiver=compile(d,compileSel,b,0,NULL,&err);
        if(!t->receiver) report(err.localizedDescription ?: @"Receiver unavailable");
        else report([NSString stringWithFormat:@"Receiver world=%d texture=%d packedLight=%d model=%d",layout.location,layout.slot,layout.packedLight,layout.model]);
    }
    objc_setAssociatedObject(original,&pipelineKey,t,OBJC_ASSOCIATION_RETAIN);
    report([NSString stringWithFormat:@"Terrain pipeline ready cutout=%d depthOnly=%d receiver=%d instanced=%d",
        t->cutout,depthOnly,t->receiver!=nil,[v containsString:@"in.i_data1"]]);
}
void DSRegister(Device d,Desc desc,Pipeline p,MTLRenderPipelineReflection *info){
    if(p){
        NSString *vs=objc_getAssociatedObject(desc.vertexFunction,&sourceKey);
        NSString *fs=desc.fragmentFunction?objc_getAssociatedObject(desc.fragmentFunction,&sourceKey):nil;
        registerCamera(p,info.vertexArguments,vs);
        DSClock *clock=clockLayout(info.vertexArguments,vs,NO) ?: clockLayout(info.fragmentArguments,fs,YES);
        if(clock){
            objc_setAssociatedObject(p,&clockKey,clock,OBJC_ASSOCIATION_RETAIN);
            report([@"Clock layout " stringByAppendingString:clock->label]);
        }
    }
    if(p) prepare(d,desc,p,info);
}
#ifndef CB_MERGED
static Pipeline OWN options(Device d,SEL s,Desc desc,MTLPipelineOption opts,Reflection r,Error e){
    MTLRenderPipelineReflection *info=nil;
    Pipeline p=compile(d,s,desc,opts|MTLPipelineOptionArgumentInfo|MTLPipelineOptionBufferTypeInfo,&info,NULL);
    if(!p) p=compile(d,s,desc,opts,&info,e);
    if(r) *r=info;
    DSRegister(d,desc,p,info);
    return p;
}
static Pipeline OWN simple(Device d,SEL s,Desc desc,Error e){
    return options(d,compileSel,desc,0,NULL,e);
}

#endif
@interface DSMap : NSObject {
@public Params params;
    id<MTLTexture> texture;
    vector_float3 light;
    V origin;
    double recorded;
    BOOL hasColor;
    unsigned solidCount,cutoutCount;
}
@end
@implementation DSMap
@end
@interface DSHistory : NSObject {
@public DSMap *previous, *current;
    vector_float3 light;
    V origin;
    vector_float3 travel;
    unsigned long long serial;
    double started;
    BOOL held;
    __weak id<MTLCommandBuffer> owner;
}
@end
@implementation DSHistory
@end
static char mapKey;
// Bedrock can split opaque and foliage draws across command buffers.
// Use a drawable boundary so each pass samples the same prior frame.
static _Atomic(unsigned long long) frameSerial;
void DSAdvanceFrame(void){frameSerial++;}
#ifndef CB_MERGED
static id (*nextDrawable)(CAMetalLayer *,SEL);
static id beginFrame(CAMetalLayer *layer,SEL sel){
    id drawable=nextDrawable(layer,sel);
    if(drawable) DSAdvanceFrame();
    return drawable;
}
#endif
// Called under the queue lock. Only committed encoders can be shared by
// successive command buffers. Never sample the map being written.
static DSHistory *historyForCommand(Command cmd,V origin){
    id queue=cmd.commandQueue;
    DSHistory *prior=objc_getAssociatedObject(queue,&mapKey);
    unsigned long long serial=frameSerial;
    double now=nowSeconds();
    Command owner=prior?prior->owner:nil;
    BOOL ready=!owner || (owner.status>=MTLCommandBufferStatusCommitted && owner.status!=MTLCommandBufferStatusError);
    if(prior && ready && dsSameFrame(serial,prior->serial,now-prior->started)){
        prior->owner=cmd;
        return prior;
    }
    DSHistory *h=[DSHistory new];
    h->owner=cmd;
    h->serial=serial;
    h->started=now;
    h->origin=origin;
    if(prior){
        DSMap *fresh=ready?prior->current:nil, *older=prior->previous;
        if(fresh && older && dsHoldMap(older->solidCount,fresh->solidCount,older->cutoutCount,
                fresh->cutoutCount,simd_length(prior->travel),now-older->recorded,prior->held)){
            h->held=YES;
            fresh=nil;
        }
        h->previous=fresh ?: older;
    }
    DSMap *prev=h->previous;
    if(prev && now-prev->recorded>.35) h->previous=prev=nil;
    if(prev && prev->origin.w && origin.w){
        V old=prev->origin;
        vector_float3 travel={dsTravel(old.x,origin.x),dsTravel(old.y,origin.y),dsTravel(old.z,origin.z)};
        if(simd_length(travel)>4) h->previous=nil;
        else h->travel=travel;
    }
    if(h->previous) h->light=h->previous->light;
    objc_setAssociatedObject(queue,&mapKey,h,OBJC_ASSOCIATION_RETAIN);
    return h;
}
static void alignMap(Params *p,NSUInteger size,DSHistory *h){
    DSMap *old=h->previous;
    if(!old || old->texture.width!=size || old->params.center.w!=p->center.w) return;
    Params a=old->params;
    float step=2*p->center.w/size;
    // Ignore floating-point variation between equivalent SunMoon triangles.
    if(simd_length(a.light.xyz-p->light.xyz)<.00004f){
        p->light.xyz=a.light.xyz;
        p->right.xyz=a.right.xyz;
        p->up.xyz=a.up.xyz;
    }
    vector_float3 delta=p->eye.xyz-(a.center.xyz-h->travel);
    p->center.xyz=p->eye.xyz
        -p->right.xyz*dsGridShift(simd_dot(delta,p->right.xyz),step)
        -p->up.xyz*dsGridShift(simd_dot(delta,p->up.xyz),step);
}
static Params parameters(vector_float3 camera,vector_float3 sun,NSUInteger *size){
    @synchronized(config){
    NSUInteger resolution=setting(@"shadow_res",256,2048);
    *size=resolution;
    BOOL classic=NO;
    sun=skyOrFallback(sun,&classic);
    float az=setting(@"azimuth",-360,360)*M_PI/180;
    float el=setting(@"elevation",1,90)*M_PI/180;
    float power=setting(@"strength",0,1);
    float len=simd_length(sun);
    if(setting(@"day_cycle",0,1) && len>0.5 && len<1.5){
        sun/=len;
        float tilt=setting(@"sun_tilt",-90,90)*M_PI/180;
        float yaw=az-M_PI_2;
        float dir[3]={sun.x,sun.y,sun.z};
        power*=orbit(dir,yaw,tilt,classic,setting(@"moon_shadows",0,1));
        sun=(vector_float3){dir[0],dir[1],dir[2]};
    } else sun=(vector_float3){cosf(el)*sinf(az),sinf(el),-cosf(el)*cosf(az)};
    vector_float3 right=(vector_float3){1,0,0}-(sun.x/(1+sun.y))*(sun+(vector_float3){0,1,0});
    vector_float3 up=simd_cross(sun,right);
    float radius=setting(@"shadow_distance",8,160), step=2*radius/resolution;
    V eye=simd_make_float4(camera,0);
    float x=simd_dot(camera,right), y=simd_dot(camera,up);
    camera+=right*(roundf(x/step)*step-x)+up*(roundf(y/step)*step-y);
    return (Params){
        simd_make_float4(camera,radius),simd_make_float4(right,setting(@"depth_bias",0,6)),
        simd_make_float4(up,setting(@"shadow_softness",0,4)),simd_make_float4(sun,power),
        {setting(@"tint_red",0,1),setting(@"tint_green",0,1),setting(@"tint_blue",0,1),0},
        {setting(@"fade_start",0,0.99),setting(@"light_fade",0,1),setting(@"cave_fade",0,1),setting(@"fog_fade",0,1)},eye
    };
    }
}
typedef void (^Draw)(Encoder);
static BOOL copyVertexField(id b,NSUInteger offset,void *out,NSUInteger size){
    if(!b || offset>[b length] || size>[b length]-offset) return NO;
    const void *ptr=[b isKindOfClass:NSData.class]?[(NSData *)b bytes]:
        ([(Buffer)b storageMode]==MTLStorageModeShared?[(Buffer)b contents]:NULL);
    if(!ptr) return NO;
    memcpy(out,(const char *)ptr+offset,size);
    return YES;
}
static vector_float3 readXYZ(id data,NSUInteger offset){
    vector_float3 value={0};
    if(!data || offset>[data length] || [data length]-offset<12) return value;
    const void *p=[data isKindOfClass:NSData.class]?[(NSData *)data bytes]:
        ([(Buffer)data storageMode]==MTLStorageModeShared?[(Buffer)data contents]:NULL);
    if(p) memcpy(&value,(const char *)p+offset,12);
    return value;
}
@interface DSEncoder : NSObject {
@public Encoder enc;
    Command command;
    Pipeline pipeline,sky;
    NSData *cameraLayout;
    BOOL projected;
    DSClock *clockLayoutInfo,*pendingClock,*sampledClock;
    Buffer pendingBuffer;
    NSUInteger pendingOffset;
    double pendingTime;
    DSTerrain *terrain;
    id vertices[31], fragment;
    id<MTLTexture> gameTextures[2],atlas;
    id<MTLDepthStencilState> gameDepth;
    id gameParams;
    NSUInteger gameParamsOffset;
    NSUInteger offsets[31], fragmentOffset;
    NSMutableArray *draws;
    DSMap *previous;
    DSHistory *history;
    NSUInteger solid,cutout,depthOnly,missing,indirect;
    Params next;
    NSUInteger mapSize;
    NSUInteger baseInstance;
    BOOL received;
}
@end
@implementation DSEncoder
- (id)forwardingTargetForSelector:(SEL)s {return enc;}
- (BOOL)respondsToSelector:(SEL)s {return [super respondsToSelector:s] || [enc respondsToSelector:s];}
- (void)setDepthStencilState:(id<MTLDepthStencilState>)state {
    gameDepth=state;
    [enc setDepthStencilState:state];
}
- (void)setRenderPipelineState:(Pipeline)p {
    [enc setRenderPipelineState:p];
    pipeline=p;
    cameraLayout=objc_getAssociatedObject(p,&cameraKey);
    NSArray *skyInfo=objc_getAssociatedObject(p,&skyKey);
    sky=skyInfo.firstObject;
    projected=[skyInfo.lastObject boolValue];
    clockLayoutInfo=objc_getAssociatedObject(p,&clockKey);
    terrain=objc_getAssociatedObject(p,&pipelineKey);
}
- (void)setVertexBuffer:(Buffer)b offset:(NSUInteger)o atIndex:(NSUInteger)i {
    [enc setVertexBuffer:b offset:o atIndex:i];
    if(i<31){vertices[i]=b;offsets[i]=o;}
}
- (void)setVertexBuffers:(const Buffer __unsafe_unretained *)b offsets:(const NSUInteger *)o withRange:(NSRange)r {
    [enc setVertexBuffers:b offsets:o withRange:r];
    for(NSUInteger j=0;j<r.length && r.location+j<31;j++){
        vertices[r.location+j]=b[j];offsets[r.location+j]=o[j];
    }
}
- (void)setVertexBufferOffset:(NSUInteger)o atIndex:(NSUInteger)i {
    [enc setVertexBufferOffset:o atIndex:i];
    if(i<31) offsets[i]=o;
}
- (void)setVertexBytes:(const void *)b length:(NSUInteger)n atIndex:(NSUInteger)i {
    [enc setVertexBytes:b length:n atIndex:i];
    if(i<31){vertices[i]=[NSData dataWithBytes:b length:n];offsets[i]=0;}
}
- (void)setFragmentTexture:(id<MTLTexture>)texture atIndex:(NSUInteger)i {
    [enc setFragmentTexture:texture atIndex:i];
    if(i==1) atlas=texture;
    if(i==14 || i==15) gameTextures[i-14]=texture;
}
- (void)setFragmentTextures:(const id<MTLTexture> __unsafe_unretained *)textures withRange:(NSRange)range {
    [enc setFragmentTextures:textures withRange:range];
    if(NSLocationInRange(1,range)) atlas=textures[1-range.location];
    for(NSUInteger i=14;i<=15;i++) if(NSLocationInRange(i,range)) gameTextures[i-14]=textures[i-range.location];
}
- (void)setFragmentBuffer:(Buffer)b offset:(NSUInteger)o atIndex:(NSUInteger)i {
    [enc setFragmentBuffer:b offset:o atIndex:i];
    if(i==29){gameParams=b;gameParamsOffset=o;}
    if(!i){fragment=b;fragmentOffset=o;}
}
- (void)setFragmentBuffers:(const Buffer __unsafe_unretained *)b offsets:(const NSUInteger *)o withRange:(NSRange)r {
    [enc setFragmentBuffers:b offsets:o withRange:r];
    if(NSLocationInRange(29,r)){gameParams=b[29-r.location];gameParamsOffset=o[29-r.location];}
    if(!r.location && r.length){fragment=b[0];fragmentOffset=o[0];}
}
- (void)setFragmentBufferOffset:(NSUInteger)o atIndex:(NSUInteger)i {
    [enc setFragmentBufferOffset:o atIndex:i];
    if(i==29) gameParamsOffset=o;
    if(!i) fragmentOffset=o;
}
- (void)setFragmentBytes:(const void *)b length:(NSUInteger)n atIndex:(NSUInteger)i {
    [enc setFragmentBytes:b length:n atIndex:i];
    if(i==29){gameParams=[NSData dataWithBytes:b length:n];gameParamsOffset=0;}
    if(!i){fragment=[NSData dataWithBytes:b length:n];fragmentOffset=0;}
}
- (void)readClock {
    DSClock *c=clockLayoutInfo;
    id data=c->fragment?fragment:vertices[0];
    NSUInteger base=c->fragment?fragmentOffset:offsets[0], n=[data length];
    if(!data || base>n || c->offset>n-base || n-base-c->offset<4) return;
    NSUInteger pos=base+c->offset;
    BOOL bytes=[data isKindOfClass:NSData.class];
    double timestamp=nowSeconds();
    if(!bytes && [(Buffer)data storageMode]==MTLStorageModePrivate){
        if((pos&3) || (pendingClock && pendingClock->classic && !c->classic)) return;
        pendingClock=c; pendingBuffer=data; pendingOffset=pos; pendingTime=timestamp;
    }else{
        const void *ptr=bytes?[(NSData *)data bytes]:[(Buffer)data contents];
        if(!ptr) return;
        float phase; memcpy(&phase,(const char *)ptr+pos,4);
        if(!(phase>=0 && phase<=1)) return;
        publishClock(c,phase,timestamp);
    }
    sampledClock=c;
}
- (void)copyPrivateClock {
    Buffer output=[command.device newBufferWithLength:4 options:MTLResourceStorageModeShared];
    if(!output) return;
    id<MTLBlitCommandEncoder> blit=[command blitCommandEncoder];
    if(!blit) return;
    [blit copyFromBuffer:pendingBuffer sourceOffset:pendingOffset toBuffer:output destinationOffset:0 size:4];
    [blit endEncoding];
    DSClock *c=pendingClock;
    double stamp=pendingTime;
    [command addCompletedHandler:^(Command done){
        if(done.status==MTLCommandBufferStatusCompleted) publishClock(c,*(float *)output.contents,stamp);
    }];
}
- (void)captureCamera {
    DSCamera layout;
    [cameraLayout getBytes:&layout length:sizeof(layout)];
    cameraLayout=nil;
    if(objc_getAssociatedObject(command,&cameraKey)) return;
    id b=vertices[0];
    if(!b || offsets[0]>[b length]) return;
    const char *ptr=[b isKindOfClass:NSData.class]?[(NSData *)b bytes]:
        ([(Buffer)b storageMode]==MTLStorageModeShared?[(Buffer)b contents]:NULL);
    if(!ptr) return;
    ptr+=offsets[0];
    NSUInteger size=[b length]-offsets[0];
    matrix_float4x4 vp;
    if(layout.combined!=NSNotFound && layout.combined+64<=size)
        memcpy(&vp,ptr+layout.combined,64);
    else if(layout.view!=NSNotFound && layout.proj!=NSNotFound &&
            layout.view+64<=size && layout.proj+64<=size){
        matrix_float4x4 view,proj;
        memcpy(&view,ptr+layout.view,64);
        memcpy(&proj,ptr+layout.proj,64);
        vp=simd_mul(proj,view);
    }else return;
    objc_setAssociatedObject(command,&cameraKey,[NSData dataWithBytes:&vp length:64],OBJC_ASSOCIATION_RETAIN);
}
- (V)sectionOrigin {
    float v[4]={0,0,0,1};
    if(terrain->instanced){
        for(unsigned i=0;i<3;i++){
            NSUInteger slot=terrain->instanceIndex[i],stride=terrain->instanceStride[i];
            if(!stride || baseInstance>NSUIntegerMax/stride) return (V){0};
            NSUInteger address=offsets[slot]+terrain->instanceOffset[i]+baseInstance*stride;
            if(address<offsets[slot] || !copyVertexField(vertices[slot],address,&v[i],4)) return (V){0};
        }
    }else{
        if(terrain->modelOffset==NSNotFound) return (V){0};
        if(!copyVertexField(vertices[0],offsets[0]+terrain->modelOffset+48,v,16)) return (V){0};
    }
    return dsValidOrigin(v)?(V){v[0],v[1],v[2],1}:(V){0};
}
- (void)submit:(Draw)draw {
    if(!shadowsEnabled){draw(enc);return;}
    if(cycleEnabled && cameraLayout) [self captureCamera];
    if(cycleEnabled && clockLayoutInfo && sampledClock!=clockLayoutInfo) [self readClock];
    // The sun tracker may add an output only in an unused slot. Never
    // displace a buffer belonging to the camera pass.
    if(cycleEnabled && sky && !vertices[8]){
        Buffer sample=[command.device newBufferWithLength:sizeof(SkyCapture) options:MTLResourceStorageModeShared];
        if(!sample){draw(enc);return;}
        memset(sample.contents,0,sizeof(SkyCapture));
        [enc setRenderPipelineState:sky];
        [enc setVertexBuffer:sample offset:0 atIndex:8];
        draw(enc);
        [enc setRenderPipelineState:pipeline];
        [enc setVertexBuffer:nil offset:0 atIndex:8];
        BOOL clip=projected;
        [command addCompletedHandler:^(Command done){
            float dir[2];
            if(done.status!=MTLCommandBufferStatusCompleted) return;
            SkyCapture *capture=sample.contents;
            if(clip && !projectedDirection(capture,dir)){
                NSData *camera=objc_getAssociatedObject(done,&cameraKey);
                if(camera.length!=64) return;
                [camera getBytes:capture->camera length:64];
                if(!projectedDirection(capture,dir)) return;
            }else if(!clip && !skyDirection(capture,dir)) return;
            @synchronized(config){
                static double logged;
                lastSun=(vector_float3){dir[0],dir[1],0};
                lastSkyTime=NSProcessInfo.processInfo.systemUptime;
                if(lastSkyTime-logged>15){
                    logged=lastSkyTime;
                    report([NSString stringWithFormat:@"SunMoon direction x=%.4f y=%.4f",dir[0],dir[1]]);
                }
            }
        }];
        return;
    }
    if(!terrain){draw(enc);return;}
    if(terrain->colorPass){
        static dispatch_once_t seen[3];
        dispatch_once(&seen[!atlas?0:atlas.width<256?1:2],^{
            report([NSString stringWithFormat:@"Terrain texture slot 1: %lux%lu, format %lu",
                (unsigned long)self->atlas.width,(unsigned long)self->atlas.height,(unsigned long)self->atlas.pixelFormat]);
        });
    }
    NSMutableArray *bindings=[NSMutableArray array];
    for(NSUInteger i=terrain->streams.firstIndex;i!=NSNotFound;i=[terrain->streams indexGreaterThanIndex:i]){
        if(i>=31 || !vertices[i]){missing++;draw(enc);return;}
        id b=vertices[i]; NSUInteger o=offsets[i];
        if([b isKindOfClass:NSData.class]){
            NSData *data=b;
            if(o>=data.length){draw(enc);return;}
            [bindings addObject:^(Encoder e){[e setVertexBytes:(const char *)data.bytes+o length:data.length-o atIndex:i];}];
        } else [bindings addObject:^(Encoder e){[e setVertexBuffer:b offset:o atIndex:i];}];
    }
    vector_float3 eye={0};
    if((!draws || (terrain->colorPass && !solid && !cutout)) && terrain->eyeOffset!=NSNotFound)
        eye=readXYZ(vertices[0],offsets[0]+terrain->eyeOffset);
    if(!draws){
        draws=[NSMutableArray array];
        id queue=command.commandQueue;
        @synchronized(queue){
            history=objc_getAssociatedObject(command,&mapKey);
            if(!history){
                history=historyForCommand(command,[self sectionOrigin]);
                objc_setAssociatedObject(command,&mapKey,history,OBJC_ASSOCIATION_RETAIN);
            }
            previous=history->previous;
        }
        next=parameters(eye,history->light,&mapSize);
    }
    if(terrain->colorPass && !solid && !cutout){
        if(terrain->lightOffset!=NSNotFound)
            history->light=readXYZ(fragment,fragmentOffset+terrain->lightOffset);
        next=parameters(eye,history->light,&mapSize);
    }
    // Depth prepasses can contain transparent water and occlusion proxies.
    // Once lit draws are available, only actual color terrain can cast.
    if(!terrain->colorPass && ((previous && previous->hasColor) || solid || cutout ||
        (history->current && history->current->hasColor))){draw(enc);return;}
    if(terrain->colorPass && !solid && !cutout && depthOnly) [draws removeAllObjects];
    if(!terrain->colorPass) depthOnly++;
    else if(terrain->cutout) cutout++;
    else solid++;
    Pipeline caster=terrain->caster;
    [draws addObject:^(Encoder e){
        [e setRenderPipelineState:caster];
        for(Draw bind in bindings) bind(e);
        draw(e);
    }];
    if(previous && terrain->receiver){
        if(terrain->overlay){
            draw(enc);
            [enc setDepthStencilState:overlayDepth];
            static dispatch_once_t once;
            dispatch_once(&once,^{report(@"Original terrain + depth-matched shadows");});
        }
        Params lookup=previous->params;
        lookup.center.xyz-=history->travel;
        lookup.eye=next.eye;
        lookup.eye.w=terrain->cutout?1:0;
        [enc setRenderPipelineState:terrain->receiver];
        [enc setFragmentTexture:previous->texture atIndex:terrain->mapSlot];
        [enc setFragmentBytes:&lookup length:sizeof(Params) atIndex:29];
        received=YES;
    }
    draw(enc);
    if(previous && terrain->receiver){
        [enc setRenderPipelineState:pipeline];
        if(terrain->overlay) [enc setDepthStencilState:gameDepth];
        [enc setFragmentTexture:gameTextures[terrain->mapSlot-14] atIndex:terrain->mapSlot];
        if([gameParams isKindOfClass:NSData.class]){
            NSData *bytes=gameParams;
            [enc setFragmentBytes:bytes.bytes length:bytes.length atIndex:29];
            if(gameParamsOffset) [enc setFragmentBufferOffset:gameParamsOffset atIndex:29];
        }else [enc setFragmentBuffer:gameParams offset:gameParams?gameParamsOffset:0 atIndex:29];
    }
}
#define INDEX_ARGS (MTLPrimitiveType)t indexCount:(NSUInteger)n indexType:(MTLIndexType)k indexBuffer:(Buffer)b indexBufferOffset:(NSUInteger)o
#define INDEX_DRAW drawIndexedPrimitives:t indexCount:n indexType:k indexBuffer:b indexBufferOffset:o
#define DRAW(...) [self submit:^(Encoder e){[e __VA_ARGS__];}]
- (void)drawIndexedPrimitives:INDEX_ARGS {DRAW(INDEX_DRAW);}
- (void)drawIndexedPrimitives:INDEX_ARGS instanceCount:(NSUInteger)c {DRAW(INDEX_DRAW instanceCount:c);}
- (void)drawIndexedPrimitives:INDEX_ARGS instanceCount:(NSUInteger)c baseVertex:(NSInteger)v baseInstance:(NSUInteger)i {
    baseInstance=i;
    DRAW(INDEX_DRAW instanceCount:c baseVertex:v baseInstance:i);
    baseInstance=0;
}
- (void)drawPrimitives:(MTLPrimitiveType)t vertexStart:(NSUInteger)v vertexCount:(NSUInteger)n {
    DRAW(drawPrimitives:t vertexStart:v vertexCount:n);
}
- (void)drawPrimitives:(MTLPrimitiveType)t vertexStart:(NSUInteger)v vertexCount:(NSUInteger)n instanceCount:(NSUInteger)c {
    DRAW(drawPrimitives:t vertexStart:v vertexCount:n instanceCount:c);
}
- (void)drawPrimitives:(MTLPrimitiveType)t vertexStart:(NSUInteger)v vertexCount:(NSUInteger)n instanceCount:(NSUInteger)c baseInstance:(NSUInteger)i {
    baseInstance=i;
    DRAW(drawPrimitives:t vertexStart:v vertexCount:n instanceCount:c baseInstance:i);
    baseInstance=0;
}
- (void)drawPrimitives:(MTLPrimitiveType)t indirectBuffer:(Buffer)b indirectBufferOffset:(NSUInteger)o {
    if(terrain) indirect++;
    DRAW(drawPrimitives:t indirectBuffer:b indirectBufferOffset:o);
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)t indexType:(MTLIndexType)k indexBuffer:(Buffer)b indexBufferOffset:(NSUInteger)o indirectBuffer:(Buffer)args indirectBufferOffset:(NSUInteger)i {
    if(terrain) indirect++;
    DRAW(drawIndexedPrimitives:t indexType:k indexBuffer:b indexBufferOffset:o indirectBuffer:args indirectBufferOffset:i);
}
- (void)endEncoding {
    [enc endEncoding];
    if(pendingBuffer) [self copyPrivateClock];
    if(!draws.count){
        if(missing){
            static dispatch_once_t once;
            dispatch_once(&once,^{report(@"Terrain pass skipped due to missing vertex streams");});
        }
        return;
    }
    DSMap *map=history->current;
    BOOL append=map!=nil && (map->hasColor || !(solid || cutout));
    if(!append){
    map=[DSMap new]; map->params=next;
    NSUInteger requested=mapSize;
    for(;mapSize;mapSize=dsSmallerMap((unsigned)mapSize)){
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:mapSize height:mapSize mipmapped:NO];
        d.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
        d.storageMode=MTLStorageModePrivate;
        map->texture=[command.device newTextureWithDescriptor:d];
        if(map->texture) break;
    }
    if(!map->texture){shadowFailure(@"Shadow allocation failed",@"Depth32Float down to 256");return;}
    if(mapSize!=requested){
        static dispatch_once_t fallback;
        dispatch_once(&fallback,^{report([NSString stringWithFormat:@"Shadow map reduced %lu to %lu",(unsigned long)requested,(unsigned long)self->mapSize]);});
        // Snap to the grid of the texture we actually allocated.
        float step=2*map->params.center.w/mapSize;
        vector_float3 eye=map->params.eye.xyz,r=map->params.right.xyz,u=map->params.up.xyz;
        map->params.center.xyz=eye-r*dsGridShift(simd_dot(eye,r),step)-u*dsGridShift(simd_dot(eye,u),step);
    }
    alignMap(&map->params,mapSize,history);
    }
    MTLRenderPassDescriptor *p=[MTLRenderPassDescriptor renderPassDescriptor];
    p.depthAttachment.texture=map->texture;
    p.depthAttachment.clearDepth=1;
    p.depthAttachment.loadAction=append?MTLLoadActionLoad:MTLLoadActionClear;
    p.depthAttachment.storeAction=MTLStoreActionStore;
    Encoder e=render(command,@selector(renderCommandEncoderWithDescriptor:),p);
    if(!e){shadowFailure(@"Shadow encoder unavailable",nil);return;}
    [e setDepthStencilState:depthState];
    [e setVertexBytes:&map->params length:sizeof(Params) atIndex:8];
    for(Draw draw in draws) draw(e);
    [e endEncoding];
    // Sample startup and occasional later submissions without waiting on the GPU.
    static unsigned submissions;
    unsigned sample=__atomic_fetch_add(&submissions,1,__ATOMIC_RELAXED);
    if(sample<8 || sample%300==0){
        BOOL receiverDrawn=received;
        [command addCompletedHandler:^(Command completed){
            if(completed.status==MTLCommandBufferStatusError){
                shadowFailure(@"GPU command failed",completed.error.localizedDescription);
            }else if(completed.status==MTLCommandBufferStatusCompleted){
                static dispatch_once_t success[2];
                dispatch_once(&success[receiverDrawn?1:0],^{report([NSString stringWithFormat:@"GPU command completed receiver=%d",receiverDrawn]);});
            }
        }];
    }
    history->current=map;
    map->hasColor|=(solid || cutout);
    map->solidCount+=(unsigned)solid;
    map->cutoutCount+=(unsigned)cutout;
    map->origin=history->origin;
    map->recorded=nowSeconds();
    @synchronized(config){
        lastTerrain=map->recorded;
        if(received) lastReceiver=lastTerrain;
    }
    map->light=history->light;
    static unsigned passes;
    if(__atomic_fetch_add(&passes,1,__ATOMIC_RELAXED)<32)
        report([NSString stringWithFormat:@"Shadow map encoded append=%d solid=%lu cutout=%lu depthOnly=%lu missing=%lu indirect=%lu frame=%llu held=%d light=%.5f,%.5f,%.5f",
            append,(unsigned long)solid,(unsigned long)cutout,(unsigned long)depthOnly,(unsigned long)missing,(unsigned long)indirect,
            history->serial,history->held,map->params.light.x,map->params.light.y,map->params.light.z]);
    draws=nil; previous=nil;
}
@end
Encoder DSWrap(Command cmd,MTLRenderPassDescriptor *p,Encoder e){
    if(!e || (!p.depthAttachment.texture && !p.colorAttachments[0].texture)) return e;
    DSEncoder *wrapper=[DSEncoder new];
    wrapper->enc=e; wrapper->command=cmd;
    return (id)wrapper;
}

static _Atomic(BOOL) metalReady;
#include "Panel.inc"

void DSStartup(NSString *docs){
    static dispatch_once_t once;
    dispatch_once(&once,^{
        logPath=[docs stringByAppendingPathComponent:@"DynamicShadows.log"];
        [@"Dynamic Shadows iOS preview 7\n" writeToFile:logPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSString *path=[docs stringByAppendingPathComponent:@"DynamicShadows.ini"];
        config=[NSMutableDictionary dictionary];
        parse(defaults);
        factorySettings=[config copy];
        settingsPath=path;
        if(![NSFileManager.defaultManager fileExistsAtPath:path])
            [defaults writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        parse([NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL]);
#ifdef CB_MERGED
        extern NSNumber *CBWaterDemoShadows(void);
        NSNumber *demo=CBWaterDemoShadows();
        if(demo){
            config[@"enabled"]=demo;
            report([NSString stringWithFormat:@"Water demo shadows=%@",demo]);
        }
#endif
        shadowsEnabled=setting(@"enabled",0,1)>0;
        report([NSString stringWithFormat:@"Phoenix compatibility OS=%@ enabled=%d resolution=%lu strength=%.2f",
            NSProcessInfo.processInfo.operatingSystemVersionString,shadowsEnabled,
            (unsigned long)setting(@"shadow_res",256,2048),setting(@"strength",0,1)]);
        cycleEnabled=setting(@"day_cycle",0,1)>0;
        indexClocks();
        shader=[metalText componentsSeparatedByString:@"// RECEIVER"];

        installPanel();
    });
}

BOOL DSSetup(Device d,IMP source,IMP pipeline,IMP encoder){
    @autoreleasepool {
        DSStartup([NSHomeDirectory() stringByAppendingPathComponent:@"Documents"]);
        report([@"Metal device " stringByAppendingString:d.name]);
        MTLDepthStencilDescriptor *z=[MTLDepthStencilDescriptor new];
        z.depthCompareFunction=MTLCompareFunctionLess;
        z.depthWriteEnabled=YES;
        depthState=[d newDepthStencilStateWithDescriptor:z];
        z.depthCompareFunction=MTLCompareFunctionEqual;
        z.depthWriteEnabled=NO;
        overlayDepth=[d newDepthStencilStateWithDescriptor:z];
        if(!source || !pipeline || !encoder || !depthState){report(@"Metal setup failed"); return NO;}
        compileSel=@selector(newRenderPipelineStateWithDescriptor:options:reflection:error:);
        compile=(void *)pipeline;
        library=(void *)source;
        render=(void *)encoder;
        metalReady=YES;
        return YES;
    }
}

#ifndef CB_MERGED
static Encoder start(Command cmd,SEL s,MTLRenderPassDescriptor *p){
    return DSWrap(cmd,p,render(cmd,s,p));
}
__attribute__((constructor)) static void install(void){
    @autoreleasepool {
        if(![NSProcessInfo.processInfo.processName isEqual:@"minecraftpe"] &&
           ![NSBundle.mainBundle.bundleIdentifier containsString:@"minecraftpe"]) return;
        Device d=MTLCreateSystemDefaultDevice();
        Command cmd=[[d newCommandQueue] commandBuffer];
        Class device=object_getClass(d),commands=object_getClass(cmd);
        SEL src=@selector(newLibraryWithSource:options:error:);
        SEL pipe=@selector(newRenderPipelineStateWithDescriptor:options:reflection:error:);
        SEL pass=@selector(renderCommandEncoderWithDescriptor:);
        if(!cmd || !DSSetup(d,class_getMethodImplementation(device,src),
            class_getMethodImplementation(device,pipe),class_getMethodImplementation(commands,pass))) return;
        hook(device,pipe,(IMP)options);
        hook(device,@selector(newRenderPipelineStateWithDescriptor:error:),(IMP)simple);
        hook(device,src,(IMP)capture);
        hook(commands,pass,(IMP)start);
        nextDrawable=(void *)hook(CAMetalLayer.class,@selector(nextDrawable),(IMP)beginFrame);
        report(@"Metal hooks installed");
    }
}
#endif
