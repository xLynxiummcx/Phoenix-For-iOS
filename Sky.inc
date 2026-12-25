// Metal has no geometry stage. For the four shipped world-space sky materials
// only, compile a second vertex function for the cubemap pipeline.
static BOOL skyEnabled;
static NSSet<NSString *> *skyVertices;
static char cubePipelineKey,cubeLayoutKey,frameKey,cameraKey;
static Texture fallbackCube,completedCube;
static Sampler cubeSampler;
enum { defaultSkySide=64 };
static unsigned skySize=defaultSkySide;
static MTLPixelFormat skyFormat=MTLPixelFormatRGBA16Float;
static NSUInteger headlessTick,skyTick,lastCapture,retryAt,failures;
static BOOL skyChecked;
static NSUInteger skySerial,completedSerial;
typedef id<MTLLibrary> Library;
static Library (*originalSource)(Device,SEL,NSString *,MTLCompileOptions *,NSError *__autoreleasing *) __attribute__((ns_returns_retained));

static NSString *canonicalVertex(NSString *s) {
    NSRange r=[s rangeOfString:@"#include <metal_stdlib>"];
    if (r.location==NSNotFound) return nil;
    return [[s substringFromIndex:r.location] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
static void indexSky(void) {
    NSMutableSet *sources=[NSMutableSet set];
    NSString *dir=[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"data/renderer/materials"];
    for (NSString *name in @[@"Sky",@"SunMoon",@"Stars",@"Clouds"]) {
        NSData *data=[NSData dataWithContentsOfFile:[dir stringByAppendingFormat:@"/%@.material.bin",name]];
        if (!data) continue;
        NSData *mark=[@"#include <metal_stdlib>" dataUsingEncoding:NSUTF8StringEncoding];
        NSUInteger at=0;
        while (at<data.length) {
            NSRange r=[data rangeOfData:mark options:0 range:NSMakeRange(at,data.length-at)];
            if (r.location==NSNotFound) break;
            const char *body=(const char *)data.bytes+r.location;
            size_t length=strnlen(body,data.length-r.location);
            at=r.location+length+1;
            NSString *s=[[NSString alloc] initWithBytes:body length:length encoding:NSUTF8StringEncoding];
            if ([s containsString:@"vertex xlatMtlMain_out"] && [s containsString:@"out._entryPointOutput_v_worldPos ="] &&
                [s containsString:@"in [[stage_in]], "] && ![s containsString:@"[[buffer(12)]]"] &&
                [s containsString:@"return out;"]) [sources addObject:canonicalVertex(s)];
        }
    }
    skyVertices=[sources copy];
    CBLog([NSString stringWithFormat:@"SkyCube indexed %lu native vertex variants",(unsigned long)sources.count]);
}

static Library __attribute__((ns_returns_retained)) skySource(Device dev,SEL sel,NSString *src,MTLCompileOptions *opts,NSError *__autoreleasing *out) {
    Library camera=originalSource(dev,sel,src,opts,out);
    if (!camera) return nil;
    if ([src containsString:@"#include <metal_stdlib>"] && [src containsString:@"out._entryPointOutput_v_worldPos ="] && [skyVertices containsObject:canonicalVertex(src)]) {
        NSString *changed=[src stringByReplacingOccurrencesOfString:@"in [[stage_in]], "
            withString:@"in [[stage_in]], constant float4& CB_SkyFace [[buffer(12)]], "];
        // SkyColor and FogColor alpha are not coverage. Only the stock base
        // sky fills its covered pixels. Leave the camera and overlays alone.
        if ([src containsString:@"out._entryPointOutput_v_color0 = mix(_mtl_u.SkyColor, _mtl_u.FogColor,"]) {
            changed=[changed stringByReplacingOccurrencesOfString:@"return out;" withString:
                @"if(CB_SkyFace.y>0.5f && CB_SkyFace.x>=0.0f) out._entryPointOutput_v_color0.w=1.0f; return out;"];
        }
        changed=[changed stringByReplacingOccurrencesOfString:@"return out;" withString:
            @"if(CB_SkyFace.y>0.5f && CB_SkyFace.x>=0.0f){"
             "float3 p=out._entryPointOutput_v_worldPos; int f=int(CB_SkyFace.x);"
             "float3 v=f==0?float3(-p.z,p.y,p.x):f==1?float3(p.z,p.y,-p.x):"
             "f==2?float3(p.x,-p.z,p.y):f==3?float3(p.x,p.z,-p.y):"
             "f==4?p:float3(-p.x,p.y,-p.z);"
             "out.gl_Position=float4(v.xy,0.5f*v.z,v.z);}return out;"];
        NSError *err=nil;
        Library result=originalSource(dev,sel,changed,opts,&err);
        id<MTLFunction> capture=[result newFunctionWithName:@"xlatMtlMain"];
        if (capture) CBRememberSkyVertex(camera,capture);
        else CBLog([NSString stringWithFormat:@"Sky capture vertex unavailable: %@",err]);
    }
    return camera;
}

@interface CBSkyFrame : NSObject
@property(nonatomic,strong) id<MTLTexture> cube;
@property(nonatomic) NSUInteger serial;
@property(nonatomic) BOOL disabled;
@property(nonatomic) BOOL ready,dirty;
@property(nonatomic) NSUInteger layers,tick;
@property(nonatomic,strong) id<MTLBuffer> check;
@end
@implementation CBSkyFrame
@end

static Texture newSkyCube(Device dev,unsigned side) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor textureCubeDescriptorWithPixelFormat:skyFormat
        size:side mipmapped:side>1];
    d.storageMode=MTLStorageModePrivate;
    d.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
    return [dev newTextureWithDescriptor:d];
}
static MTLRenderPassDescriptor *facePass(Texture cube,int face,BOOL clear) {
    MTLRenderPassDescriptor *p=[MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture=cube;
    p.colorAttachments[0].slice=face;
    p.colorAttachments[0].loadAction=clear ? MTLLoadActionClear : MTLLoadActionLoad;
    p.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0);
    p.colorAttachments[0].storeAction=MTLStoreActionStore;
    return p;
}
#include "SkyCheck.inc"
// The first eligible sky draw in a command buffer starts an update. Never
// publish a partially rendered cube to another command buffer.
static CBSkyFrame *beginSky(Command cmd,unsigned requested) {
    CBSkyFrame *frame=objc_getAssociatedObject(cmd,&frameKey);
    if (frame) return frame.disabled ? nil : frame;
    frame=[CBSkyFrame new];
    objc_setAssociatedObject(cmd,&frameKey,frame,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @synchronized (CBSkyFrame.class) {
        // Count display frames when available, with a headless fallback.
        frame.tick=skyTick ? headlessTick+skyTick : ++headlessTick;
        if (!cbSkyDue(frame.tick,lastCapture,retryAt)) {
            frame.disabled=YES;
            return nil;
        }
        frame.serial=++skySerial;
        lastCapture=frame.tick;
        skySize=requested;
    }
    frame.cube=newSkyCube(cmd.device,requested);
    if (!frame.cube) { skyFailure(frame); return nil; }
    [cmd addCompletedHandler:^(Command finished){
        if (finished.status!=MTLCommandBufferStatusCompleted || !frame.ready || frame.dirty || frame.disabled) {
            skyFailure(frame);
            return;
        }
        if (frame.check) checkSkyEdges(frame);
        if (frame.serial==1 || frame.check)
            CBLog([NSString stringWithFormat:@"SkyCube captured 6 faces, frame=%lu side=%lu interval=8 layers=%lu", (unsigned long)frame.tick,(unsigned long)frame.cube.width,(unsigned long)frame.layers]);
        @synchronized (CBSkyFrame.class) {
            if (frame.serial>completedSerial) {
                failures=retryAt=0;
                completedCube=frame.cube;
                completedSerial=frame.serial;
            }
        }
    }];
    return frame;
}
static Texture skyForDraw(Command cmd) {
    CBSkyFrame *frame=cmd ? objc_getAssociatedObject(cmd,&frameKey) : nil;
    if (frame.ready && !frame.dirty && !frame.disabled) return frame.cube;
    @synchronized (CBSkyFrame.class) { return completedCube ?: fallbackCube; }
}
