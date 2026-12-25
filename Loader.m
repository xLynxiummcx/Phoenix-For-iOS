// Adapted from HynisLoader Tweak.x (GPLv3).
#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>
#import "fishhook.h"
#include "CapturePolicy.h"
#include <CommonCrypto/CommonDigest.h>
#include <unistd.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include "TextureRepair.h"
extern void DSStartup(NSString *docs);
extern void CBInstall(int mode,BOOL sky,BOOL buffers);
static FILE *(*orig_fopen)(const char *,const char *);
static NSString *logPath;
static NSArray<NSString *> *roots;

void CBLog(NSString *message) {
    @synchronized (logPath) {
        NSLog(@"[CustomBuffers] %@",message);
        FILE *f=fopen(logPath.fileSystemRepresentation,"a");
        if (f) {
            fseek(f,0,SEEK_END);
            if (ftell(f)<65536) fprintf(f,"%s\n",message.UTF8String);
            fclose(f);
        }
    }
}
static id readJSON(NSString *path) {
    NSData *data=[NSData dataWithContentsOfFile:path];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
}
static NSArray *activeRoots(NSString *docs) {
    NSString *base=[docs stringByAppendingPathComponent:@"games/com.mojang"];
    NSFileManager *fm=NSFileManager.defaultManager;
    NSMutableDictionary *packs=[NSMutableDictionary dictionary];
    for (NSString *folder in @[@"resource_packs",@"development_resource_packs"]) {
        NSString *dir=[base stringByAppendingPathComponent:folder];
        NSMutableArray *paths=[NSMutableArray array];
        for (NSString *item in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
            NSString *parent=[dir stringByAppendingPathComponent:item];
            [paths addObject:parent];
            if (![fm fileExistsAtPath:[parent stringByAppendingPathComponent:@"manifest.json"]])
                for (NSString *child in [fm contentsOfDirectoryAtPath:parent error:NULL])
                    [paths addObject:[parent stringByAppendingPathComponent:child]];
        }
        for (NSString *path in paths) {
            if (![fm fileExistsAtPath:[path stringByAppendingPathComponent:@"renderer"]] &&
                ![fm fileExistsAtPath:[path stringByAppendingPathComponent:@"subpacks"]]) continue;
            id manifest=readJSON([path stringByAppendingPathComponent:@"manifest.json"]);
            if (![manifest isKindOfClass:NSDictionary.class]) continue;
            id header=manifest[@"header"];
            if (![header isKindOfClass:NSDictionary.class]) continue;
            if ([header[@"uuid"] isKindOfClass:NSString.class]) packs[[header[@"uuid"] lowercaseString]]=path;
            if ([manifest[@"modules"] isKindOfClass:NSArray.class]) for (id m in manifest[@"modules"])
                if ([m isKindOfClass:NSDictionary.class] && [m[@"uuid"] isKindOfClass:NSString.class])
                    packs[[m[@"uuid"] lowercaseString]]=path;
        }
    }
    NSMutableArray *result=[NSMutableArray array];
    id active=readJSON([base stringByAppendingPathComponent:@"minecraftpe/global_resource_packs.json"]);
    if ([active isKindOfClass:NSArray.class]) for (id item in active) {
        if (![item isKindOfClass:NSDictionary.class] || ![item[@"pack_id"] isKindOfClass:NSString.class]) continue;
        NSString *root=packs[[item[@"pack_id"] lowercaseString]];
        if (!root) continue;
        NSString *sub=item[@"subpack"] ?: @"default";
        if ([sub isKindOfClass:NSString.class] && sub.length && [sub.lastPathComponent isEqual:sub] && ![sub isEqual:@".."])
            [result addObject:[root stringByAppendingFormat:@"/subpacks/%@",sub]];
        [result addObject:root];
    }
    return result;
}
static void materialDigest(const void *bytes,uint32_t size,unsigned char *out){
    CC_SHA256(bytes,size,out);
}
// Use a seekable, unlinked stream. The original file stays open at byte zero
// until the full material has been validated and the replacement is ready.
static FILE *materialStream(NSString *path,FILE *original){
    int input=fileno(original);
    struct stat st;
    if(input<0 || fstat(input,&st) || !S_ISREG(st.st_mode) ||
       st.st_size<80 || st.st_size>UINT32_MAX) return original;
    size_t size=(size_t)st.st_size;
    // Private mapping keeps changes off disk and avoids a full heap copy of large packs.
    void *bytes=mmap(NULL,size,PROT_READ|PROT_WRITE,MAP_PRIVATE,input,0);
    if(bytes==MAP_FAILED) return original;
    int count=phoenixRepairTextures(bytes,size,materialDigest);
    if(!count){munmap(bytes,size);return original;}
    NSString *pattern=[NSTemporaryDirectory() stringByAppendingPathComponent:@"Phoenix-XXXXXX"];
    char *name=strdup(pattern.fileSystemRepresentation);
    if(!name){munmap(bytes,size);return original;}
    int fd=mkstemp(name);
    if(fd>=0) unlink(name);
    free(name);
    if(fd<0){munmap(bytes,size);return original;}
    FILE *stream=fdopen(fd,"w+b");
    if(!stream){close(fd);munmap(bytes,size);return original;}
    size_t written=fwrite(bytes,1,size,stream);
    munmap(bytes,size);
    if(written!=size || fflush(stream) || fseek(stream,0,SEEK_SET)){
        fclose(stream);
        return original;
    }
    fclose(original);
    CBLog([NSString stringWithFormat:@"Automatic texture repair %@: %d bindings",path.lastPathComponent,count]);
    return stream;
}
static FILE *hook_fopen(const char *path,const char *mode) {
    const char *match=path && mode[0]=='r' && !strchr(mode,'+') ? strstr(path,"data/renderer/") : NULL;
    if (match && !strstr(match,"..")) @autoreleasepool {
        NSString *relative=[NSString stringWithUTF8String:match+5];
        if (relative) for (NSString *root in roots) {
            NSString *file=[root stringByAppendingPathComponent:relative];
            FILE *f=orig_fopen(file.fileSystemRepresentation,mode);
            if (f) {
                CBLog([@"Loaded " stringByAppendingString:relative]);
                if([relative hasPrefix:@"renderer/materials/"] && [relative hasSuffix:@".material.bin"]) return materialStream(file,f);
                return f;
            }
        }
    }
    return orig_fopen(path,mode);
}
// Match the same first material that hook_fopen serves.
NSNumber *CBWaterDemoShadows(void) {
    for (NSString *root in roots) {
        NSString *file=[root stringByAppendingPathComponent:@"renderer/materials/RenderChunk.material.bin"];
        if (![NSFileManager.defaultManager fileExistsAtPath:file]) continue;
        id manifest=readJSON([root stringByAppendingPathComponent:@"manifest.json"]);
        if (![manifest isKindOfClass:NSDictionary.class]) return nil;
        id header=manifest[@"header"];
        if (![header isKindOfClass:NSDictionary.class] || ![header[@"uuid"] isKindOfClass:NSString.class]) return nil;
        NSString *uuid=[header[@"uuid"] lowercaseString];
        if ([uuid isEqual:@"c1754b8f-3793-48f5-8258-c5794bf656aa"]) return @1;
        if ([uuid isEqual:@"ae2427de-f3ec-46d5-baa6-1ebc36ea32ab"]) return @0;
        return nil;
    }
    return nil;
}
static BOOL needsBuffers(BOOL *sky) {
    NSMutableSet *seen=[NSMutableSet set];
    BOOL enabled=NO;
    NSArray *names=@[@"ScreenBuffer",@"SceneDepthBuffer",@"SkyCube",@"CB_SkyFace",@"NearFar",@"NearPlane",@"FarPlane"];
    for (NSString *root in roots) {
        NSString *dir=[root stringByAppendingPathComponent:@"renderer/materials"];
        for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:NULL]) @autoreleasepool {
            if (![name hasSuffix:@".material.bin"] || [seen containsObject:name]) continue;
            [seen addObject:name];
            NSData *data=[NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:name]
                options:NSDataReadingMappedIfSafe error:NULL];
            if (!data) continue;
            NSRange range=NSMakeRange(0,data.length);
            for (NSString *key in names) {
                if ([data rangeOfData:[key dataUsingEncoding:NSUTF8StringEncoding] options:0 range:range].location==NSNotFound) continue;
                enabled=YES;
                if ([key isEqual:@"SkyCube"] || [key isEqual:@"CB_SkyFace"]) *sky=YES;
            }
            if (*sky) return YES;
        }
    }
    return enabled;
}
static void startPhoenix(NSString *stage) {
    @autoreleasepool {
        NSBundle *app=NSBundle.mainBundle;
        NSString *exe=app.executablePath.lastPathComponent;
        if (![app.bundleIdentifier.lowercaseString containsString:@"minecraftpe"] &&
            ![NSProcessInfo.processInfo.processName.lowercaseString isEqual:@"minecraftpe"] &&
            ![exe.lowercaseString isEqual:@"minecraftpe"] &&
            ![NSFileManager.defaultManager fileExistsAtPath:[app.bundlePath
                stringByAppendingPathComponent:@"data/renderer/materials/RenderChunk.material.bin"]]) {
            NSLog(@"[Phoenix] Skipped host without Minecraft identity or terrain material");
            return;
        }
        // Only commit to startup once the host is identifiable. The constructor
        // and the main-queue fallback must never install the hooks twice.
        static dispatch_once_t started;
        dispatch_once(&started,^{
            NSError *error=nil;
            NSURL *folder=[NSFileManager.defaultManager URLForDirectory:NSDocumentDirectory inDomain:NSUserDomainMask
                appropriateForURL:nil create:YES error:&error];
            if(!folder) NSLog(@"[Phoenix] Documents unavailable: %@",error);
            NSString *docs=folder.path ?: [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
            logPath=[docs stringByAppendingPathComponent:@"CustomBuffers.log"];
            if(![@"Phoenix | CustomBuffers v3.7 + Dynamic Shadows preview 7\n" writeToFile:logPath atomically:YES encoding:NSUTF8StringEncoding error:&error])
                NSLog(@"[Phoenix] Cannot write startup log: %@",error);
            CBLog([NSString stringWithFormat:@"Phoenix startup 4 stage=%@ executable=%@ bundle=%@",stage,exe,app.bundleIdentifier]);
            roots=activeRoots(docs);
            NSString *ini=[docs stringByAppendingPathComponent:@"CustomBuffers11.ini"];
            if (![NSFileManager.defaultManager fileExistsAtPath:ini]) {
                NSString *defaults=@"[ScreenBuffer]\n; 0 = native, 1 = automatic, 2 = always flip color\nFlipY=1\n";
                [defaults writeToFile:ini atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            }
            FILE *f=fopen(ini.fileSystemRepresentation,"r");
            int mode=cbReadMode(f);
            if (f) fclose(f);
            CBLog([NSString stringWithFormat:@"Game %@, pack paths %lu, FlipY=%d",
                [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"],(unsigned long)roots.count,mode]);
            BOOL sky=NO;
            BOOL buffers=needsBuffers(&sky);
            DSStartup(docs);
            CBInstall(mode,sky,buffers);
            if(roots.count){
                struct rebinding entry={"fopen",hook_fopen,(void **)&orig_fopen};
                rebind_symbols_image((void *)_dyld_get_image_header(0),_dyld_get_image_vmaddr_slide(0),&entry,1);
                CBLog([NSString stringWithFormat:@"Hynis loader, fopen import found %d",orig_fopen!=NULL]);
            }else CBLog(@"Vanilla startup, no material overrides");
        });
    }
}

__attribute__((constructor)) static void loadBuffers(void) {
    @autoreleasepool {
        NSLog(@"[Phoenix] Initializer entered");
        startPhoenix(@"constructor");
    }
}

@interface PhoenixLaunchObserver : NSObject
@end
@implementation PhoenixLaunchObserver
+ (void)load {
    // Defer the retry until the app has entered its main run loop. Keep the
    // early constructor for engines that compile shaders during launch.
    dispatch_async(dispatch_get_main_queue(),^{
        startPhoenix(@"main queue");
        if(logPath) CBLog(@"Phoenix main queue active");
    });
}
@end
