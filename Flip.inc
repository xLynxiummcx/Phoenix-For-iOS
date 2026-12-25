// DX11 applies the flip after viewport cropping. Use the same integer texel mapping.
static NSString *const flipSource =
    @"#include <metal_stdlib>\nusing namespace metal;\n"
    "vertex float4 cbVertex(uint i [[vertex_id]]) {"
    "return float4(i==1?3.0f:-1.0f,i==2?3.0f:-1.0f,0.0f,1.0f);}"
    "fragment float4 cbFlip(float4 p [[position]],texture2d<float,access::read> src [[texture(0)]]) {"
    "uint2 q=uint2(p.xy); q.y=src.get_height()-1u-q.y; return src.read(q);}";
static id<MTLLibrary> flipLib;
static NSMutableDictionary *flipStates;
static Texture flipSnapshot(Command cmd,Texture src) {
    if (!src || !flipLib || src.device!=flipLib.device) return nil;
    NSNumber *key=@(src.pixelFormat);
    id<MTLRenderPipelineState> pipeline;
    @synchronized (flipStates) {
        id cached=flipStates[key];
        if (cached==NSNull.null) return nil;
        pipeline=cached;
        if (!pipeline) {
            MTLRenderPipelineDescriptor *d=[MTLRenderPipelineDescriptor new];
            d.vertexFunction=[flipLib newFunctionWithName:@"cbVertex"];
            d.fragmentFunction=[flipLib newFunctionWithName:@"cbFlip"];
            d.colorAttachments[0].pixelFormat=src.pixelFormat;
            NSError *error=nil;
            pipeline=[src.device newRenderPipelineStateWithDescriptor:d error:&error];
            flipStates[key]=pipeline ?: (id)NSNull.null;
            if (!pipeline) {
                CBLog([NSString stringWithFormat:@"Flip unavailable, using native color. %@",error]);
                return nil;
            }
        }
    }
    Texture dst=makeTarget(src,src.width,src.height,YES);
    if (!dst) return nil;
    MTLRenderPassDescriptor *p=[MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture=dst;
    p.colorAttachments[0].loadAction=MTLLoadActionDontCare;
    p.colorAttachments[0].storeAction=MTLStoreActionStore;
    Encoder e=render(cmd,renderSEL,p);
    if (!e) return nil;
    [e setRenderPipelineState:pipeline];
    [e setFragmentTexture:src atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
    return dst;
}
