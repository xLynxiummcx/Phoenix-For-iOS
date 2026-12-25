#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <objc/runtime.h>
#include "CapturePolicy.h"
#include "Camera.h"
#include "DynamicShadowsIOS/Bridge.h"

extern void CBLog(NSString *);
typedef id<MTLRenderCommandEncoder> Encoder;
typedef id<MTLTexture> Texture;
typedef id<MTLCommandBuffer> Command;
typedef id<MTLDevice> Device;
typedef id<MTLRenderPipelineState> Pipeline;
typedef id<MTLSamplerState> Sampler;
static Texture white,farDepth;
static Sampler linearClamp,pointClamp;
static Encoder (*render)(Command,SEL,MTLRenderPassDescriptor *);
static SEL renderSEL,compileSEL;
static char slotsKey;
static int flipMode=1;
static BOOL useBuffers,useShadows;
// Only game passes (including resumed passes) participate in shadow tracking.
// Internal resolves, flips, cube faces and shadow maps use raw Metal encoders.
static Encoder gamePass(Command cmd,MTLRenderPassDescriptor *p) {
    Encoder e=render(cmd,renderSEL,p);
    return useShadows ? DSWrap(cmd,p,e) : e;
}
#include "Uniforms.inc"
#include "Sky.inc"
typedef struct { NSInteger color,depth,colorSampler,depthSampler,sky,skySampler; BOOL flip; } Slots;
static const Slots emptySlots={-1,-1,-1,-1,-1,-1,NO};

static void registerSlots(Pipeline state,MTLRenderPipelineReflection *reflection) {
    Slots slots=emptySlots;
    if (!state) return;
    CBLayout layout=shaderLayout(reflection);
    if (layout.planes || layout.face || layout.projection || layout.stage[0].f[CBSide].width || layout.stage[1].f[CBSide].width)
        objc_setAssociatedObject(state,&layoutKey,[NSValue value:&layout withObjCType:@encode(CBLayout)],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL sky=NO;
    CBField *fragment=layout.stage[1].f;
    BOOL planes=fragment[CBPair].width || fragment[CBNear].width || fragment[CBFar].width;
    if (layout.planes || layout.face)
        CBLog([NSString stringWithFormat:@"Uniforms NearFar=%d CB_SkyFace=%d",layout.planes,layout.face]);
    for (MTLArgument *a in reflection.fragmentArguments) {
        if (!a.active) continue;
        if (a.type==MTLArgumentTypeSampler) {
            if ([a.name isEqual:@"s_SkyCubeSampler"] || [a.name isEqual:@"SkyCubeSampler"]) slots.skySampler=a.index;
            if ([a.name isEqual:@"s_ScreenBufferSampler"]) slots.colorSampler=a.index;
            if ([a.name isEqual:@"s_SceneDepthBufferSampler"]) slots.depthSampler=a.index;
        } else if (a.type==MTLArgumentTypeTexture) {
            NSString *name=a.name;
            if ([name hasPrefix:@"s_"]) name=[name substringFromIndex:2];
            if ([name hasSuffix:@"Texture"]) name=[name substringToIndex:name.length-7];
            if ([name isEqual:@"ScreenBuffer"]) slots.color=a.index;
            if ([name isEqual:@"SceneDepthBuffer"]) slots.depth=a.index;
            if ([name isEqual:@"SkyCube"] && a.textureType==MTLTextureTypeCube) { sky=YES; slots.sky=a.index; }
        }
    }
    if (slots.color<0 && slots.depth<0 && !sky) return;
    slots.flip=cbFlip(flipMode,slots.color>=0,slots.depth>=0,sky,planes);
    objc_setAssociatedObject(state,&slotsKey,[NSValue value:&slots withObjCType:@encode(Slots)],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CBLog([NSString stringWithFormat:@"Pipeline color %ld depth %ld SkyCube %ld planes %d flip %d",
        (long)slots.color,(long)slots.depth,(long)slots.sky,planes,slots.flip]);
}

static BOOL usable(Texture t) {
    return !t || ((t.textureType==MTLTextureType2D || (t.textureType==MTLTextureType2DMultisample &&
        [t.device supportsFamily:MTLGPUFamilyApple4])) && !t.framebufferOnly && t.storageMode!=MTLStorageModeMemoryless);
}
static Texture makeTarget(Texture src,NSUInteger w,NSUInteger h,BOOL renderable) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:src.pixelFormat width:w height:h mipmapped:NO];
    d.storageMode=MTLStorageModePrivate;
    d.usage=MTLTextureUsageShaderRead | (renderable ? MTLTextureUsageRenderTarget : 0);
    return [src.device newTextureWithDescriptor:d];
}
static Texture snapshot(id<MTLBlitCommandEncoder> b,Texture src,CBRegion r) {
    if (!src || !b) return nil;
    Texture dst=makeTarget(src,r.w,r.h,NO);
    if (dst) [b copyFromTexture:src sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(r.x,r.y,0)
        sourceSize:MTLSizeMake(r.w,r.h,1) toTexture:dst destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
    return dst;
}
static Texture resolveSnapshot(Command cmd,Texture src,BOOL isDepth) {
    if (!src || (isDepth && src.pixelFormat!=MTLPixelFormatDepth32Float)) return nil;
    Texture target=makeTarget(src,src.width,src.height,YES);
    if (!target) return nil;
    MTLRenderPassDescriptor *p=[MTLRenderPassDescriptor renderPassDescriptor];
    MTLRenderPassAttachmentDescriptor *a=p.colorAttachments[0];
    if (isDepth) a=p.depthAttachment;
    a.texture=src;
    a.resolveTexture=target;
    a.loadAction=MTLLoadActionLoad;
    a.storeAction=MTLStoreActionStoreAndMultisampleResolve;
    Encoder e=render(cmd,renderSEL,p);
    if (!e) return nil;
    [e endEncoding];
    return target;
}
#include "Flip.inc"

@interface CBEncoder : NSObject {
@public
    Encoder enc;
    Command command;
    MTLRenderPassDescriptor *pass;
    Texture color,depth,flipped;
    CBViewport viewport,lastViewport;
    Pipeline currentPipeline,cubePipeline;
    CBBindings bindings;
    CBLayout layout,cubeLayout;
    CBPlanes camera;
    unsigned side;
    BOOL uniforms,hasCamera;
    Texture gameTextures[128];
    Sampler gameSamplers[16];
    Slots active;
    BOOL copiedColor,copiedDepth,triedFlip;
    NSMutableDictionary<NSString *,void (^)(Encoder)> *state;
}
@end

@implementation CBEncoder
- (id)forwardingTargetForSelector:(SEL)sel { return enc; }
- (BOOL)respondsToSelector:(SEL)sel { return [super respondsToSelector:sel] || [enc respondsToSelector:sel]; }
- (void)endEncoding {
    [enc endEncoding];
    if (skyEnabled) finishSky(command);
    enc=nil; command=nil; pass=nil; state=nil; color=nil; depth=nil; flipped=nil; currentPipeline=nil;
}
- (void)capture {
    if (!pass) {
        static dispatch_once_t warning;
        dispatch_once(&warning,^{ CBLog(@"Unsupported render target, 1x1 fallback. Try disabling anti-aliasing."); });
        return;
    }
    if (!cbSameViewport(viewport,lastViewport)) {
        color=nil; depth=nil; flipped=nil;
        copiedColor=copiedDepth=triedFlip=NO;
        lastViewport=viewport;
    }
    BOOL wantColor=active.color>=0 && !copiedColor;
    BOOL wantDepth=active.depth>=0 && !copiedDepth;
    BOOL wantFlip=active.flip && !triedFlip;
    CBSkyFrame *pending=active.sky>=0 ? objc_getAssociatedObject(command,&frameKey) : nil;
    if (!wantColor && !wantDepth && !wantFlip && !pending.dirty) return;
    Texture source=pass.colorAttachments[0].texture;
    Texture z=pass.depthAttachment.texture;
    CBRegion r=cbRegion(viewport,(unsigned)source.width,(unsigned)source.height);
    BOOL crop=r.w!=source.width || r.h!=source.height;
    BOOL msaa=source.sampleCount>1;
    if (z && (z.width!=source.width || z.height!=source.height)) z=nil;
    [enc endEncoding];
    if (pending.dirty) finishSky(command);
    if (msaa) {
        if (wantColor) source=resolveSnapshot(command,source,NO);
        if (wantDepth) z=resolveSnapshot(command,z,YES);
    }
    if (msaa && !crop) {
        if (wantColor) color=source;
        if (wantDepth) depth=z;
    } else if (wantColor || wantDepth) {
        id<MTLBlitCommandEncoder> b=[command blitCommandEncoder];
        if (wantColor) color=snapshot(b,source,r);
        if (wantDepth) depth=snapshot(b,z,r);
        [b endEncoding];
    }
    copiedColor |= wantColor;
    copiedDepth |= wantDepth;
    if (wantFlip) {
        flipped=flipSnapshot(command,color);
        triedFlip=YES;
    }
    enc=gamePass(command,pass);
    [enc setRenderPipelineState:currentPipeline];
    for (void (^apply)(Encoder) in state.allValues) apply(enc);
    static dispatch_once_t seen[4];
    dispatch_once(&seen[(crop?2:0)+(active.flip?1:0)],^{
        CBLog([NSString stringWithFormat:@"Scene capture x=%u y=%u %ux%u color=%d depth=%d flipped=%d",
            r.x,r.y,r.w,r.h,self->color!=nil,self->depth!=nil,self->active.flip && self->flipped!=nil]);
    });
}
- (void)setRenderPipelineState:(Pipeline)pipeline {
    if (currentPipeline==pipeline) return;
    active=emptySlots;
    currentPipeline=pipeline;
    id replay=objc_getAssociatedObject(pipeline,&cubePipelineKey);
    cubePipeline=(replay==NSNull.null) ? pipeline : replay;
    NSValue *info=objc_getAssociatedObject(pipeline,&layoutKey);
    if (info) [info getValue:&layout size:sizeof layout];
    else memset(&layout,0,sizeof layout);
    NSValue *cubeInfo=objc_getAssociatedObject(pipeline,&cubeLayoutKey);
    if (cubeInfo) [cubeInfo getValue:&cubeLayout size:sizeof cubeLayout];
    else memset(&cubeLayout,0,sizeof cubeLayout);
    // A sky draw must keep the original bindings even if capture is skipped.
    uniforms=!layout.face && !cubePipeline &&
        (layout.planes || layout.stage[0].f[CBSide].width || layout.stage[1].f[CBSide].width);
    NSValue *v=objc_getAssociatedObject(pipeline,&slotsKey);
    if (v) [v getValue:&active size:sizeof(active)];
    [enc setRenderPipelineState:pipeline];
}
// Override the reflected slots for this draw only. Capture after viewport setup.
- (void)bindScene:(BOOL)use {
    if (use && (active.color>=0 || active.depth>=0 || active.sky>=0)) [self capture];
    if (active.sky>=0 && active.sky<128) {
        Texture cube=use ? skyForDraw(command) : gameTextures[active.sky];
        if (cube || !use) [enc setFragmentTexture:cube atIndex:active.sky];
        NSInteger i=active.skySampler;
        if (i>=0 && i<16 && cubeSampler)
            [enc setFragmentSamplerState:use ? cubeSampler : gameSamplers[i] atIndex:i];
    }
    if (uniforms && !bindUniforms(enc,&bindings,&layout,camera,-1,side,!use)) {
        static dispatch_once_t once;
        dispatch_once(&once,^{ CBLog(@"Unreadable uniform block, keeping game binding"); });
    }
    if (active.color>=0 && active.color<128) {
        Texture selected=(active.flip && flipped) ? flipped : color;
        [enc setFragmentTexture:use ? (selected ?: white) : gameTextures[active.color] atIndex:active.color];
        NSInteger i=active.colorSampler;
        if (i>=0 && i<16 && linearClamp)
            [enc setFragmentSamplerState:use ? linearClamp : gameSamplers[i] atIndex:i];
    }
    if (active.depth>=0 && active.depth<128) {
        [enc setFragmentTexture:use ? (depth ?: farDepth) : gameTextures[active.depth] atIndex:active.depth];
        NSInteger i=active.depthSampler;
        if (i>=0 && i<16 && pointClamp)
            [enc setFragmentSamplerState:use ? pointClamp : gameSamplers[i] atIndex:i];
    }
}
#include "SkyDraw.inc"
#define DRAW(...) do { if (cubePipeline || uniforms || active.color>=0 || active.depth>=0 || active.sky>=0) { [self customDraw:^(Encoder target){ [target __VA_ARGS__]; }]; } else { if (layout.projection && !hasCamera) [self updateCamera]; [enc __VA_ARGS__]; } } while(0)
- (void)drawPrimitives:(MTLPrimitiveType)t vertexStart:(NSUInteger)s vertexCount:(NSUInteger)n {
    DRAW(drawPrimitives:t vertexStart:s vertexCount:n);
}
- (void)drawPrimitives:(MTLPrimitiveType)t vertexStart:(NSUInteger)s vertexCount:(NSUInteger)n instanceCount:(NSUInteger)c {
    DRAW(drawPrimitives:t vertexStart:s vertexCount:n instanceCount:c);
}
- (void)drawPrimitives:(MTLPrimitiveType)t vertexStart:(NSUInteger)s vertexCount:(NSUInteger)n instanceCount:(NSUInteger)c baseInstance:(NSUInteger)i {
    DRAW(drawPrimitives:t vertexStart:s vertexCount:n instanceCount:c baseInstance:i);
}
- (void)drawPrimitives:(MTLPrimitiveType)t indirectBuffer:(id<MTLBuffer>)b indirectBufferOffset:(NSUInteger)o {
    DRAW(drawPrimitives:t indirectBuffer:b indirectBufferOffset:o);
}
#define INDEX_ARGS (MTLPrimitiveType)t indexCount:(NSUInteger)n indexType:(MTLIndexType)k indexBuffer:(id<MTLBuffer>)b indexBufferOffset:(NSUInteger)o
#define INDEX_DRAW drawIndexedPrimitives:t indexCount:n indexType:k indexBuffer:b indexBufferOffset:o
- (void)drawIndexedPrimitives:INDEX_ARGS {
    DRAW(INDEX_DRAW);
}
- (void)drawIndexedPrimitives:INDEX_ARGS instanceCount:(NSUInteger)c {
    DRAW(INDEX_DRAW instanceCount:c);
}
- (void)drawIndexedPrimitives:INDEX_ARGS instanceCount:(NSUInteger)c baseVertex:(NSInteger)v baseInstance:(NSUInteger)i {
    DRAW(INDEX_DRAW instanceCount:c baseVertex:v baseInstance:i);
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)t indexType:(MTLIndexType)k indexBuffer:(id<MTLBuffer>)b indexBufferOffset:(NSUInteger)o indirectBuffer:(id<MTLBuffer>)ind indirectBufferOffset:(NSUInteger)off {
    DRAW(drawIndexedPrimitives:t indexType:k indexBuffer:b indexBufferOffset:o indirectBuffer:ind indirectBufferOffset:off);
}
#define RECORD(KEY,...) do { [enc __VA_ARGS__]; if (pass) state[KEY]=^(Encoder e){ [e __VA_ARGS__]; }; } while(0)
#define SETTER(NAME,TYPE) - (void)NAME:(TYPE)x { RECORD(NSStringFromSelector(_cmd),NAME:x); }
- (void)setViewport:(MTLViewport)v {
    viewport=(CBViewport){v.originX,v.originY,v.width,v.height};
    RECORD(@"viewport",setViewport:v);
}
- (void)setViewports:(const MTLViewport *)views count:(NSUInteger)count {
    if (count==1) { [self setViewport:views[0]]; return; }
    viewport=(CBViewport){0};
    [enc setViewports:views count:count];
    if (pass) {
        NSData *copy=[NSData dataWithBytes:views length:count*sizeof(MTLViewport)];
        state[@"viewport"]=^(Encoder e){ [e setViewports:copy.bytes count:count]; };
    }
}
SETTER(setScissorRect,MTLScissorRect)
SETTER(setCullMode,MTLCullMode)
SETTER(setFrontFacingWinding,MTLWinding)
SETTER(setDepthStencilState,id<MTLDepthStencilState>)
SETTER(setStencilReferenceValue,uint32_t)
SETTER(setTriangleFillMode,MTLTriangleFillMode)
SETTER(setDepthClipMode,MTLDepthClipMode)
- (void)setDepthBias:(float)b slopeScale:(float)s clamp:(float)c {
    RECORD(@"bias",setDepthBias:b slopeScale:s clamp:c);
}
- (void)setBlendColorRed:(float)r green:(float)g blue:(float)b alpha:(float)a {
    RECORD(@"blend",setBlendColorRed:r green:g blue:b alpha:a);
}
- (void)setStencilFrontReferenceValue:(uint32_t)f backReferenceValue:(uint32_t)b {
    RECORD(@"stencil",setStencilFrontReferenceValue:f backReferenceValue:b);
}
- (void)setVisibilityResultMode:(MTLVisibilityResultMode)m offset:(NSUInteger)o {
    RECORD(@"visible",setVisibilityResultMode:m offset:o);
}
#define KEY ([NSString stringWithFormat:@"%@%lu",NSStringFromSelector(_cmd),(unsigned long)i])
// A capture ends the current encoder. Replay the latest binding for each
// stage/slot, including ring offsets, independent of dictionary iteration order.
#define BUFFER(STAGE,K) \
- (void)set##STAGE##Buffer:(id<MTLBuffer>)b offset:(NSUInteger)o atIndex:(NSUInteger)i { \
    if (i<31) { bindings.buffer[K][i]=b; bindings.bytes[K][i]=nil; bindings.offset[K][i]=o; } \
    RECORD(KEY,set##STAGE##Buffer:b offset:o atIndex:i); \
} \
- (void)set##STAGE##Buffers:(const id<MTLBuffer> __unsafe_unretained *)items offsets:(const NSUInteger *)offsets withRange:(NSRange)r { \
    for (NSUInteger j=0;j<r.length;j++) [self set##STAGE##Buffer:items[j] offset:offsets?offsets[j]:0 atIndex:r.location+j]; \
} \
- (void)set##STAGE##Bytes:(const void *)ptr length:(NSUInteger)n atIndex:(NSUInteger)i { \
    [enc set##STAGE##Bytes:ptr length:n atIndex:i]; \
    if(i>=31) return; \
    bindings.bytes[K][i]=[NSData dataWithBytes:ptr length:n]; \
    bindings.buffer[K][i]=nil; bindings.offset[K][i]=0; \
    [self record##STAGE##Bytes:i]; \
} \
- (void)record##STAGE##Bytes:(NSUInteger)i { \
    if(!pass) return; \
    NSData *data=bindings.bytes[K][i]; NSUInteger o=bindings.offset[K][i]; \
    NSString *key=[NSString stringWithFormat:@"%@%lu",NSStringFromSelector(@selector(set##STAGE##Buffer:offset:atIndex:)),(unsigned long)i]; \
    state[key]=^(Encoder e){ [e set##STAGE##Bytes:data.bytes length:data.length atIndex:i]; \
        if(o) [e set##STAGE##BufferOffset:o atIndex:i]; }; \
} \
- (void)set##STAGE##BufferOffset:(NSUInteger)o atIndex:(NSUInteger)i { \
    if(i<31 && bindings.buffer[K][i]) { [self set##STAGE##Buffer:bindings.buffer[K][i] offset:o atIndex:i]; return; } \
    [enc set##STAGE##BufferOffset:o atIndex:i]; \
    if(i<31 && bindings.bytes[K][i]) { bindings.offset[K][i]=o; [self record##STAGE##Bytes:i]; } \
}
BUFFER(Fragment,1)
BUFFER(Vertex,0)
#undef BUFFER
- (void)setFragmentTextures:(const Texture __unsafe_unretained *)items withRange:(NSRange)r {
    for (NSUInteger j=0;j<r.length;j++) [self setFragmentTexture:items[j] atIndex:r.location+j];
}
#define RESOURCE(NAME,TYPE) - (void)NAME:(TYPE)t atIndex:(NSUInteger)i { RECORD(KEY,NAME:t atIndex:i); }
RESOURCE(setVertexTexture,Texture)
RESOURCE(setVertexSamplerState,Sampler)
- (void)setFragmentSamplerState:(Sampler)t atIndex:(NSUInteger)i {
    if (i<16) gameSamplers[i]=t;
    RECORD(KEY,setFragmentSamplerState:t atIndex:i);
}
- (void)setFragmentTexture:(Texture)t atIndex:(NSUInteger)i {
    if (i<128) gameTextures[i]=t;
    RECORD(KEY,setFragmentTexture:t atIndex:i);
}
@end

static Encoder startPass(Command cmd,SEL sel,MTLRenderPassDescriptor *input) {
    if (!useBuffers) return gamePass(cmd,input);
    MTLRenderPassDescriptor *p=[input copy];
    BOOL ok=p.colorAttachments[0].texture && !p.colorAttachments[1].texture;
    NSArray *attachments=@[p.colorAttachments[0],p.depthAttachment,p.stencilAttachment];
    for (MTLRenderPassAttachmentDescriptor *a in attachments)
        if (a.texture && (!usable(a.texture) || a.level || a.slice || (a.resolveTexture && (a.texture.sampleCount==1 || a==p.stencilAttachment || a.storeAction==MTLStoreActionUnknown)))) ok=NO;
    if (ok) for (MTLRenderPassAttachmentDescriptor *a in attachments)
        if (a.texture) {
            if (a.resolveTexture && (a.storeAction==MTLStoreActionMultisampleResolve ||
                                    a.storeAction==MTLStoreActionStoreAndMultisampleResolve))
                a.storeAction=MTLStoreActionStoreAndMultisampleResolve;
            else a.storeAction=MTLStoreActionStore;
        }
    Encoder underlying=gamePass(cmd,p);
    if (!underlying) return nil;
    CBEncoder *wrapper=[CBEncoder new];
    wrapper->enc=underlying;
    wrapper->active=emptySlots;
    wrapper->camera=(CBPlanes){0.05f,512.0f};
    wrapper->side=defaultSkySide;
    wrapper->command=cmd;
    if (ok) {
        for (MTLRenderPassAttachmentDescriptor *a in attachments)
            if (a.texture) a.loadAction=MTLLoadActionLoad;
        wrapper->pass=p;
        wrapper->state=[NSMutableDictionary dictionary];
    }
    return (id)wrapper;
}

typedef MTLRenderPipelineDescriptor *Descriptor;
typedef MTLRenderPipelineReflection *__autoreleasing *Reflection;
typedef NSError *__autoreleasing *ErrorOut;
static Pipeline (*compileOriginal)(Device,SEL,Descriptor,MTLPipelineOption,Reflection,ErrorOut) __attribute__((ns_returns_retained));
static Pipeline __attribute__((ns_returns_retained)) compileOptions(Device dev,SEL sel,Descriptor desc,MTLPipelineOption opts,Reflection out,ErrorOut err) {
    MTLRenderPipelineReflection *reflection=nil;
    Pipeline result=compileOriginal(dev,sel,desc,opts|MTLPipelineOptionArgumentInfo|MTLPipelineOptionBufferTypeInfo,&reflection,NULL);
    if (!result) result=compileOriginal(dev,sel,desc,opts,&reflection,err);
    if (out) *out=reflection;
    if (!result && err && *err) CBLog([NSString stringWithFormat:@"Pipeline failed: %@",(*err).localizedDescription]);
    if (useShadows && result) DSRegister(dev,desc,result,reflection);
    if (!useBuffers) return result;
    registerSlots(result,reflection);
    if (skyEnabled && result) {
        NSValue *info=objc_getAssociatedObject(result,&layoutKey);
        CBLayout data={0};
        if (info) [info getValue:&data size:sizeof data];
        id<MTLFunction> capture=CBSkyVertex(desc.vertexFunction);
        if ((capture || data.face) && !objc_getAssociatedObject(result,&slotsKey)) {
            MTLRenderPipelineDescriptor *face=[desc copy];
            if (capture) face.vertexFunction=capture;
            face.rasterSampleCount=1;
            face.alphaToCoverageEnabled=NO;
            face.alphaToOneEnabled=NO;
            face.colorAttachments[0].pixelFormat=skyFormat;
            face.colorAttachments[0].writeMask=MTLColorWriteMaskAll;
            // Full custom skies write absolute radiance. Stock stars and clouds composite.
            if (data.stage[1].f[CBFace].width) face.colorAttachments[0].blendingEnabled=NO;
            face.depthAttachmentPixelFormat=MTLPixelFormatInvalid;
            face.stencilAttachmentPixelFormat=MTLPixelFormatInvalid;
            NSError *failure=nil;
            MTLRenderPipelineReflection *cubeReflection=nil;
            Pipeline cube=compileOriginal(dev,sel,face,MTLPipelineOptionArgumentInfo|MTLPipelineOptionBufferTypeInfo,&cubeReflection,&failure);
            CBLayout cubeLayout=shaderLayout(cubeReflection);
            if (cube && !cubeLayout.face) {
                CBLog(@"Sky capture missing face input, keeping original camera");
                return result;
            }
            if (cube) objc_setAssociatedObject(result,&cubeLayoutKey,[NSValue value:&cubeLayout withObjCType:@encode(CBLayout)],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (cube==result && cube)
                objc_setAssociatedObject(result,&cubePipelineKey,NSNull.null,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            else if (cube)
                objc_setAssociatedObject(result,&cubePipelineKey,cube,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            else if (failure) CBLog([NSString stringWithFormat:@"Sky pipeline failed: %@",failure]);
        }
    }
    return result;
}
static Pipeline __attribute__((ns_returns_retained)) compileSimple(Device dev,SEL sel,Descriptor desc,ErrorOut err) {
    return compileOptions(dev,compileSEL,desc,0,NULL,err);
}
static IMP replace(Class cls,SEL sel,IMP imp) {
    Method m=class_getInstanceMethod(cls,sel);
    if(!m) return NULL;
    IMP old=method_getImplementation(m);
    class_replaceMethod(cls,sel,imp,method_getTypeEncoding(m));
    return old;
}
static Texture (*makeTexture)(Device,SEL,MTLTextureDescriptor *) __attribute__((ns_returns_retained));
static Texture __attribute__((ns_returns_retained)) backedTexture(Device dev,SEL sel,MTLTextureDescriptor *d) {
    if (d.storageMode==MTLStorageModeMemoryless && (d.textureType==MTLTextureType2D || d.textureType==MTLTextureType2DMultisample)) {
        MTLTextureDescriptor *backed=[d copy];
        backed.storageMode=MTLStorageModePrivate;
        Texture result=makeTexture(dev,sel,backed);
        if (result) return result;
    }
    return makeTexture(dev,sel,d);
}
static id (*nextDrawable)(CAMetalLayer *,SEL);
static id drawable(CAMetalLayer *layer,SEL sel) {
    if (useBuffers && layer.framebufferOnly) layer.framebufferOnly=NO;
    id frame=nextDrawable(layer,sel);
    if (frame && skyEnabled) @synchronized (CBSkyFrame.class) { ++skyTick; }
    if (frame && useShadows) DSAdvanceFrame();
    return frame;
}
static Library __attribute__((ns_returns_retained)) gameSource(Device dev,SEL sel,NSString *src,MTLCompileOptions *opts,ErrorOut err) {
    Library lib=skyEnabled ? skySource(dev,sel,src,opts,err) : originalSource(dev,sel,src,opts,err);
    // Shadow sampling uses the camera shader, never the cube-face projection.
    if (useShadows) DSRemember(lib,src);
    return lib;
}
static void setupBuffers(Device dev,Command cmd) {
    MTLRenderPassDescriptor *p=[MTLRenderPassDescriptor renderPassDescriptor];
    MTLTextureDescriptor *t=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:1 height:1 mipmapped:NO];
    t.storageMode=MTLStorageModePrivate;
    t.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
    white=[dev newTextureWithDescriptor:t];
    t.pixelFormat=MTLPixelFormatDepth32Float;
    farDepth=[dev newTextureWithDescriptor:t];
    p.colorAttachments[0].texture=white;
    p.colorAttachments[0].clearColor=MTLClearColorMake(1,1,1,1);
    p.colorAttachments[0].loadAction=MTLLoadActionClear;
    p.colorAttachments[0].storeAction=MTLStoreActionStore;
    p.depthAttachment.texture=farDepth;
    p.depthAttachment.loadAction=MTLLoadActionClear;
    p.depthAttachment.storeAction=MTLStoreActionStore;
    [[cmd renderCommandEncoderWithDescriptor:p] endEncoding];
    if (skyEnabled) {
        // Select a common render target format before compiling face pipelines.
        if (!newSkyCube(dev,defaultSkySide)) skyFormat=MTLPixelFormatRGBA8Unorm;
        fallbackCube=newSkyCube(dev,1);
        if (fallbackCube) for (int f=0;f<6;f++)
            [[cmd renderCommandEncoderWithDescriptor:facePass(fallbackCube,f,YES)] endEncoding];
    }
    [cmd commit];
    [cmd waitUntilCompleted];
    MTLSamplerDescriptor *sampler=[MTLSamplerDescriptor new];
    sampler.sAddressMode=sampler.tAddressMode=MTLSamplerAddressModeClampToEdge;
    sampler.minFilter=sampler.magFilter=MTLSamplerMinMagFilterNearest;
    pointClamp=[dev newSamplerStateWithDescriptor:sampler];
    sampler.minFilter=sampler.magFilter=MTLSamplerMinMagFilterLinear;
    linearClamp=[dev newSamplerStateWithDescriptor:sampler];
    if (skyEnabled) {
        sampler.rAddressMode=MTLSamplerAddressModeClampToEdge;
        sampler.mipFilter=MTLSamplerMipFilterLinear;
        cubeSampler=[dev newSamplerStateWithDescriptor:sampler];
        indexSky();
    }
    if (flipMode!=0) {
        NSError *error=nil;
        flipLib=[dev newLibraryWithSource:flipSource options:nil error:&error];
        flipStates=[NSMutableDictionary dictionary];
        if (!flipLib) CBLog([NSString stringWithFormat:@"Flip unavailable, using native color. %@",error]);
    }
}
static void installMetal(int mode,BOOL sky,BOOL buffers,unsigned attempt) {
    useBuffers=buffers;
    skyEnabled=sky;
    flipMode=mode;
    Device dev=MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> q=[dev newCommandQueue];
    Command cmd=[q commandBuffer];
    if (!cmd) {
        CBLog([NSString stringWithFormat:@"Metal startup failed device=%d queue=%d command=0",dev!=nil,q!=nil]);
        if(attempt<3) dispatch_after(dispatch_time(DISPATCH_TIME_NOW,attempt*NSEC_PER_SEC),
            dispatch_get_main_queue(),^{installMetal(mode,sky,buffers,attempt+1);});
        return;
    }
    CBLog([@"Metal device " stringByAppendingString:dev.name]);
    compileSEL=@selector(newRenderPipelineStateWithDescriptor:options:reflection:error:);
    renderSEL=@selector(renderCommandEncoderWithDescriptor:);
    SEL src=@selector(newLibraryWithSource:options:error:);
    Class device=object_getClass(dev),commands=object_getClass(cmd);
    if(!class_getInstanceMethod(device,src) || !class_getInstanceMethod(device,compileSEL) ||
       !class_getInstanceMethod(commands,renderSEL)){
        CBLog(@"Metal capture methods unavailable");
        return;
    }
    if (buffers) setupBuffers(dev,cmd);
    useShadows=DSSetup(dev,class_getMethodImplementation(device,src),
        class_getMethodImplementation(device,compileSEL),class_getMethodImplementation(commands,renderSEL));
    CBLog([NSString stringWithFormat:@"Shared Metal hooks buffers=%d sky=%d shadows=%d",buffers,sky,useShadows]);
    if (!buffers && !useShadows) return;
    originalSource=(void *)replace(device,src,(IMP)gameSource);
    compileOriginal=(void *)replace(object_getClass(dev),compileSEL,(IMP)compileOptions);
    replace(object_getClass(dev),@selector(newRenderPipelineStateWithDescriptor:error:),(IMP)compileSimple);
    render=(void *)replace(object_getClass(cmd),renderSEL,(IMP)startPass);
    if (buffers) makeTexture=(void *)replace(object_getClass(dev),@selector(newTextureWithDescriptor:),(IMP)backedTexture);
    nextDrawable=(void *)replace(CAMetalLayer.class,@selector(nextDrawable),(IMP)drawable);
}
void CBInstall(int mode,BOOL sky,BOOL buffers) {
    installMetal(mode,sky,buffers,0);
}
