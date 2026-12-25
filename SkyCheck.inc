// Read back only one small mip asynchronously. Rows are aligned for Metal blits.
static void skyFailure(CBSkyFrame *frame) {
    frame.disabled=YES;
    @synchronized (CBSkyFrame.class) {
        if (frame.serial<completedSerial) return;
        if (frame.check) skyChecked=NO;
        failures=MIN(failures+1,10u);
        retryAt=frame.tick+300*failures;
        CBLog([NSString stringWithFormat:@"SkyCube capture failed, retry in %lu frames",(unsigned long)(300*failures)]);
    }
}
static void finishSky(Command cmd) {
    CBSkyFrame *frame=objc_getAssociatedObject(cmd,&frameKey);
    if (!frame.dirty || frame.disabled) return;
    id<MTLBlitCommandEncoder> b=[cmd blitCommandEncoder];
    if (!b) { frame.disabled=YES; return; }
    [b generateMipmapsForTexture:frame.cube];
    NSUInteger n=frame.cube.width,mip=0;
    while (n>64) { n>>=1; ++mip; }
    @synchronized (CBSkyFrame.class) {
        if (!skyChecked && completedCube) {
            frame.check=[cmd.device newBufferWithLength:6*n*512 options:MTLResourceStorageModeShared];
            skyChecked=frame.check!=nil;
        }
    }
    if (frame.check) for (NSUInteger f=0;f<6;f++)
        [b copyFromTexture:frame.cube sourceSlice:f sourceLevel:mip sourceOrigin:MTLOriginMake(0,0,0)
            sourceSize:MTLSizeMake(n,n,1) toBuffer:frame.check destinationOffset:f*n*512
            destinationBytesPerRow:512 destinationBytesPerImage:n*512];
    [b endEncoding];
    frame.dirty=NO;
    frame.ready=YES;
}
static unsigned edgeIndex(unsigned edge,unsigned i,unsigned n) {
    // left, right, top, bottom in Metal texture coordinates
    return edge==0 ? i*n : edge==1 ? i*n+n-1 : edge==2 ? i : (n-1)*n+i;
}
static void checkSkyEdges(CBSkyFrame *frame) {
    static const unsigned pairs[][5]={{1,2,2,0,0},{0,2,2,1,1},{1,3,3,0,1},{0,3,3,1,0},{1,1,4,0,0},{0,0,4,1,0},{2,3,4,2,0},{3,2,4,3,0},{0,1,5,0,0},{1,0,5,1,0},{2,2,5,2,1},{3,3,5,3,1}};
    unsigned n=(unsigned)frame.cube.width;
    while(n>64) n>>=1;
    BOOL fp=frame.cube.pixelFormat==MTLPixelFormatRGBA16Float;
    unsigned bytes=fp?8:4,empty=0,unique=0;
    uint64_t hashes[6]={0};
    const unsigned char *data=frame.check.contents;
    for (unsigned f=0;f<6;f++) {
        for (unsigned i=0;i<n*n;i++) {
            const unsigned char *p=data+(f*n+i/n)*512+(i%n)*bytes;
            for(unsigned j=0;j<bytes;j++) hashes[f]=hashes[f]*131+p[j];
            empty+=(fp ? (float)((const __fp16 *)p)[3] : p[3]/255.f)<0.5f;
        }
        unsigned j=0;
        while(j<f && hashes[j]!=hashes[f]) ++j;
        unique+=j==f;
    }
    float total=0,peak=0;
    for (unsigned e=0;e<12;e++) for (unsigned i=0;i<n;i++) {
        const unsigned *pair=pairs[e];
        float rgb[2][3];
        for (unsigned k=0;k<2;k++) {
            unsigned pos=edgeIndex(pair[k*2+1],k && pair[4]?n-1-i:i,n);
            const unsigned char *p=data+(pair[k*2]*n+pos/n)*512+(pos%n)*bytes;
            for (int c=0;c<3;c++) rgb[k][c]=fp ? (float)((const __fp16 *)p)[c] : p[c]/255.f;
        }
        float delta=0;
        for(int c=0;c<3;c++) delta=fmaxf(delta,fabsf(rgb[0][c]-rgb[1][c]));
        total+=delta;
        peak=fmaxf(peak,delta);
    }
    CBLog([NSString stringWithFormat:@"SkyCube check side=%u unique=%u/6 empty=%u/%u edgeMean=%.5f edgeMax=%.5f",
        n,unique,empty,6*n*n,total/(12*n),peak]);
}
