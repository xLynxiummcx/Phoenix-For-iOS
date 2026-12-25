#import ".cache/Demo.h"
extern BOOL CBDemoEnabled(void);
extern void CBLog(NSString *);
typedef id<MTLLibrary> Library;
static Library (*originalSource)(id,SEL,NSString *,MTLCompileOptions *,NSError *__autoreleasing *) __attribute__((ns_returns_retained));

static NSString *patchWater(NSString *source) {
    if (![source containsString:@"fragment xlatMtlMain_out"] ||
        [source containsString:@"s_ScreenBuffer"] || [source containsString:@"s_SceneDepthBuffer"]) return nil;
    NSRange start=[source rangeOfString:@"xlatMtlMain_out out = {};"];
    NSRange end=[source rangeOfString:@"return out;" options:NSBackwardsSearch];
    if (start.location==NSNotFound || end.location==NSNotFound || end.location<=start.location) return nil;
    NSString *body=[source substringWithRange:NSMakeRange(start.location,end.location-start.location)];
    uint64_t h=14695981039346656037ULL;
    for (const unsigned char *p=(const unsigned char *)body.UTF8String; *p; p++)
        if (*p>32) h=(h^*p)*1099511628211ULL;
    int slot=worldSlot(h);
    if (!slot || ![source containsString:@"in [[stage_in]], "] ||
        ![source containsString:@"struct xlatMtlMain_in"] || [source containsString:@"[[position]]"]) return nil;
    NSMutableString *s=[source mutableCopy];
    [s insertString:effect atIndex:end.location];
    NSRange tag=[s rangeOfString:@"struct xlatMtlMain_in"];
    NSRange brace=[s rangeOfString:@"{" options:0 range:NSMakeRange(NSMaxRange(tag),s.length-NSMaxRange(tag))];
    if (brace.location==NSNotFound) return nil;
    [s insertString:[NSString stringWithFormat:@"\n    float3 cbWorld [[user(locn%d)]];\n",slot] atIndex:NSMaxRange(brace)];
    [s insertString:@"float4 cbPos [[position]], constant float4& NearFar [[buffer(13)]], texturecube<float> s_SkyCube [[texture(9)]], texture2d<float> s_ScreenBuffer [[texture(14)]], depth2d<float> s_SceneDepthBuffer [[texture(15)]], constant float& cbSeconds [[buffer(15)]], "
        atIndex:NSMaxRange([s rangeOfString:@"in [[stage_in]], "])];
    return s;
}

static Library __attribute__((ns_returns_retained)) loadSource(id dev, SEL sel, NSString *src, MTLCompileOptions *opts, NSError *__autoreleasing *out) {
    static dispatch_once_t first;
    dispatch_once(&first,^{ CBLog(@"Metal source compiler observed"); });
    NSString *changed=CBDemoEnabled()?patchWater(src):nil;
    if (changed) {
        NSError *error=nil;
        Library library=originalSource(dev,sel,changed,opts,&error);
        if (library) {
            CBLog(@"Built-in water fragment compiled");
            return library;
        }
        CBLog([NSString stringWithFormat:@"Water compilation failed, using original: %@",error.localizedDescription]);
    }
    if ([src containsString:@"s_ScreenBuffer"] || [src containsString:@"s_SceneDepthBuffer"])
        CBLog(@"Custom material reached Metal");
    return originalSource(dev,sel,src,opts,out);
}
