extern void CBLog(NSString *);
typedef id<MTLLibrary> Library;
static Library (*originalSource)(id,SEL,NSString *,MTLCompileOptions *,NSError *__autoreleasing *) __attribute__((ns_returns_retained));

// NXH v15.24 has two distinct Metal bodies in its eight RenderChunk materials.
// Fingerprint the source without whitespace or a possible renderer preamble.
// Corrected packs and other shaders must pass through unchanged.
static NSString *nxhSource(NSString *src) {
    if (![src containsString:@"s_ScreenBuffer.sample(s_ScreenBufferSampler"] ||
        ![src containsString:@"s_ScreenBuffer [[texture(5)]]"]) return nil;
    NSRange start=[src rangeOfString:@"#include <metal_stdlib>"];
    if (start.location==NSNotFound) return nil;
    __attribute__((objc_precise_lifetime)) NSString *body=[src substringFromIndex:start.location];
    const unsigned char *p=(const unsigned char *)body.UTF8String;
    uint64_t h=14695981039346656037ULL;
    for (; p && *p; ++p) if (*p>32) h=(h^*p)*1099511628211ULL;
    if (h!=17733509206562847134ULL && h!=11515091028269386741ULL) return nil;
    NSRange scale=[src rangeOfString:@".w)) * 0.5;"];
    if (scale.location==NSNotFound) return nil;
    return [src stringByReplacingCharactersInRange:scale withString:@".w)) * float2(0.5,-0.5);"];
}

static Library __attribute__((ns_returns_retained)) loadSource(id dev, SEL sel, NSString *src, MTLCompileOptions *opts, NSError *__autoreleasing *out) {
    NSString *changed=nxhSource(src);
    if (changed) {
        NSError *error=nil;
        Library library=originalSource(dev,sel,changed,opts,&error);
        if (library) {
            CBLog(@"NXH 15.24 reflection Y corrected at texture 5");
            return library;
        }
        CBLog([NSString stringWithFormat:@"NXH compile failed, using original: %@",error.localizedDescription]);
    }
    return originalSource(dev,sel,src,opts,out);
}
