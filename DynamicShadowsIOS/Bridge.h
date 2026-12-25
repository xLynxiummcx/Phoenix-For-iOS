#import <Metal/Metal.h>
#import <objc/runtime.h>

// Pass unhooked Metal implementations to shadow variants and map replay.
void DSStartup(NSString *docs);
BOOL DSSetup(id<MTLDevice> device, IMP source, IMP pipeline, IMP encoder);
void DSRemember(id<MTLLibrary> library, NSString *source);
void CBRememberSkyVertex(id<MTLLibrary> library, id<MTLFunction> capture);
id<MTLFunction> CBSkyVertex(id<MTLFunction> camera);
void DSRegister(id<MTLDevice> device, MTLRenderPipelineDescriptor *descriptor,
                id<MTLRenderPipelineState> pipeline, MTLRenderPipelineReflection *reflection);
void DSAdvanceFrame(void);
id<MTLRenderCommandEncoder> DSWrap(id<MTLCommandBuffer> command,
    MTLRenderPassDescriptor *pass, id<MTLRenderCommandEncoder> encoder);
