// Methods of CBEncoder. The game binds a shared buffer plus byte offset per stage.
- (void)updateCamera {
    CBPlanes next;
    if (readPlanes(&bindings,&layout,&next)) {
        if (!hasCamera || camera.nearZ!=next.nearZ || camera.farZ!=next.farZ)
            objc_setAssociatedObject(command,&cameraKey,[NSValue value:&next withObjCType:@encode(CBPlanes)],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        camera=next;
        hasCamera=YES;
    } else if (layout.planes && !hasCamera) {
        NSValue *prior=objc_getAssociatedObject(command,&cameraKey);
        if (prior) { [prior getValue:&camera size:sizeof camera]; hasCamera=YES; }
    }
}
- (void)customDraw:(void (^)(Encoder))draw {
    if (layout.planes || (layout.projection && !hasCamera)) [self updateCamera];
    if (layout.planes) {
        static dispatch_once_t logged[2];
        dispatch_once(&logged[hasCamera?1:0],^{
            CBLog([NSString stringWithFormat:@"NearFar=(%.6f, %.4f) projection=%d",
                self->camera.nearZ,self->camera.farZ,self->hasCamera]);
        });
    }
    if (cubePipeline || layout.stage[0].f[CBSide].width || layout.stage[1].f[CBSide].width) {
        @synchronized (CBSkyFrame.class) { side=skySize; }
        side=readSide(&bindings,&layout,side);
    }
    if (!cubePipeline) {
        [self bindScene:YES];
        draw(enc);
        [self bindScene:NO];
        return;
    }
    // The visible sky always draws first, without any temporary bindings.
    draw(enc);
    if (!pass) return;
    CBSkyFrame *frame=beginSky(command,side);
    if (!frame) return;
    [enc endEncoding];
    unsigned n=(unsigned)frame.cube.width;
    // Preserve the camera pass's geometry, material resources and blending.
    // Never replay camera depth, visibility queries, viewport or scissors into a face.
    for (int f=0;f<6;f++) {
        Encoder e=render(command,renderSEL,facePass(frame.cube,f,!frame.layers));
        if (!e) { frame.disabled=YES; break; }
        [e setRenderPipelineState:cubePipeline];
        for (NSString *key in state) {
            if ([key hasPrefix:@"setVertex"] || [key hasPrefix:@"setFragment"] || [key isEqual:@"blend"])
                state[key](e);
        }
        [e setViewport:(MTLViewport){0,0,n,n,0,1}];
        [e setCullMode:MTLCullModeNone];
        if (bindUniforms(e,&bindings,&cubeLayout,camera,f,n,NO)) draw(e);
        else frame.disabled=YES;
        [e endEncoding];
        if (frame.disabled) break;
    }
    if (!frame.disabled) {
        frame.layers++;
        frame.dirty=YES;
    }
    enc=gamePass(command,pass);
    [enc setRenderPipelineState:currentPipeline];
    for (void (^apply)(Encoder) in state.allValues) apply(enc);
}
