// Reflected offsets are relative to the current Metal buffer binding, not
// absolute offsets in the shared upload ring.
typedef struct { NSUInteger index,offset,size,width; } CBField;
typedef struct { CBField f[CBFields]; } CBStage;
typedef struct { CBStage stage[2]; BOOL planes,face,projection; } CBLayout;
static char layoutKey;
typedef struct { id<MTLBuffer> buffer[2][31]; NSData *bytes[2][31]; NSUInteger offset[2][31]; } CBBindings;

static void recordField(CBStage *s,NSString *name,MTLDataType type,NSUInteger index,NSUInteger offset,NSUInteger size) {
    int field=-1;
    if ([name isEqual:@"NearFar"]) field=CBPair;
    else if ([name isEqual:@"NearPlane"]) field=CBNear;
    else if ([name isEqual:@"FarPlane"]) field=CBFar;
    else if ([name isEqual:@"CB_SkyFace"]) field=CBFace;
    else if ([name isEqual:@"SkyCubeResolution"]) field=CBSide;
    else if ([name isEqual:@"u_proj"]) field=CBProj;
    if (field<0 || index>=31) return;
    NSUInteger width=type==MTLDataTypeFloat4x4 ? 64 : type==MTLDataTypeFloat4 ? 16 :
        type==MTLDataTypeFloat3 ? 12 : type==MTLDataTypeFloat2 ? 8 : type==MTLDataTypeFloat ? 4 : 0;
    if (!width || (field==CBProj)!=(width==64) || (field==CBFace && width!=16)) return;
    if (!size) size=width;
    if (offset>size || width>size-offset || size>65536) return;
    s->f[field]=(CBField){index,offset,size,width};
}
static void walkStruct(CBStage *s,MTLStructType *type,NSUInteger index,NSUInteger offset,NSUInteger size) {
    for (MTLStructMember *m in type.members) {
        if (m.dataType==MTLDataTypeStruct) walkStruct(s,m.structType,index,offset+m.offset,size);
        else if (m.dataType==MTLDataTypeArray && m.arrayType.arrayLength==1)
            recordField(s,m.name,m.arrayType.elementType,index,offset+m.offset,size);
        else recordField(s,m.name,m.dataType,index,offset+m.offset,size);
    }
}
static CBLayout shaderLayout(MTLRenderPipelineReflection *reflection) {
    CBLayout layout={0};
    for (int k=0;k<2;k++) {
        CBStage *s=&layout.stage[k];
        NSArray *args=k ? reflection.fragmentArguments : reflection.vertexArguments;
        for (MTLArgument *a in args) {
            if (!a.active || a.type!=MTLArgumentTypeBuffer || a.index>=31) continue;
            if (a.bufferDataType==MTLDataTypeStruct)
                walkStruct(s,a.bufferStructType,a.index,0,a.bufferDataSize);
            else recordField(s,a.name,a.bufferDataType,a.index,0,a.bufferDataSize);
        }
        layout.planes |= s->f[CBPair].width || s->f[CBNear].width || s->f[CBFar].width;
        layout.face |= s->f[CBFace].width>0;
        layout.projection |= s->f[CBProj].width>0;
    }
    return layout;
}
static const void *cbBytes(CBBindings *bindings,int k,CBField f) {
    if (!f.width) return NULL;
    id<MTLBuffer> b=bindings->buffer[k][f.index];
    NSUInteger off=bindings->offset[k][f.index];
    NSData *data=bindings->bytes[k][f.index];
    if (data) return off<=data.length && f.size<=data.length-off ? (const char *)data.bytes+off : NULL;
    if (!b || b.storageMode==MTLStorageModePrivate || off>b.length || f.size>b.length-off) return NULL;
    return b.contents ? (const char *)b.contents+off : NULL;
}
static BOOL readPlanes(CBBindings *bindings,CBLayout *layout,CBPlanes *planes) {
    for (int k=0;k<2;k++) {
        CBField f=layout->stage[k].f[CBProj];
        const char *bytes=cbBytes(bindings,k,f);
        if (bytes) {
            float matrix[16];
            memcpy(matrix,bytes+f.offset,sizeof matrix);
            if (cbCamera(matrix,planes)) return YES;
        }
    }
    return NO;
}
static unsigned readSide(CBBindings *bindings,CBLayout *layout,unsigned fallback) {
    for (int k=0;k<2;k++) {
        CBField f=layout->stage[k].f[CBSide];
        const char *bytes=cbBytes(bindings,k,f);
        if (bytes) {
            float side;
            memcpy(&side,bytes+f.offset,4);
            return cbSide(side,fallback);
        }
    }
    return fallback;
}
static BOOL bindUniforms(Encoder e,CBBindings *bindings,CBLayout *layout,CBPlanes planes,int face,unsigned side,BOOL restore) {
    if (layout->face && (face<0 || face>=6 || restore)) return NO;
    BOOL success=YES;
    for (int k=0;k<2;k++) {
        CBField *fields=layout->stage[k].f;
        uint32_t done=0;
        for (int j=0;j<CBProj;j++) {
            CBField f=fields[j];
            if (!f.width || (done & (1u<<f.index))) continue;
            done |= 1u<<f.index;
            NSUInteger i=f.index;
            if (restore) {
                id<MTLBuffer> b=bindings->buffer[k][i];
                NSUInteger offset=bindings->offset[k][i];
                NSData *data=bindings->bytes[k][i];
                if (data) {
                    if (k) {
                        [e setFragmentBytes:data.bytes length:data.length atIndex:i];
                        if (offset) [e setFragmentBufferOffset:offset atIndex:i];
                    } else {
                        [e setVertexBytes:data.bytes length:data.length atIndex:i];
                        if (offset) [e setVertexBufferOffset:offset atIndex:i];
                    }
                    continue;
                }
                if (k) [e setFragmentBuffer:b offset:offset atIndex:i];
                else [e setVertexBuffer:b offset:offset atIndex:i];
                continue;
            }
            const void *src=cbBytes(bindings,k,f);
            if (!src && (f.offset || f.size>f.width)) { success=NO; continue; }
            // Never mutate the game's uniform ring. Metal copies small blocks immediately.
            unsigned char small[4096];
            id<MTLBuffer> temp=nil;
            if (f.size>sizeof small) {
                temp=[e.device newBufferWithLength:f.size options:MTLResourceStorageModeShared];
                if (!temp) { success=NO; continue; }
            }
            void *dst=temp ? temp.contents : small;
            if (src) memcpy(dst,src,f.size);
            else memset(dst,0,f.size);
            for (int m=j;m<CBProj;m++) {
                CBField slot=fields[m];
                if (slot.width && slot.index==i && slot.size==f.size)
                    cbWriteValue((char *)dst+slot.offset,(unsigned)slot.width,m,planes,face,side);
            }
            if (k) {
                if (temp) [e setFragmentBuffer:temp offset:0 atIndex:i];
                else [e setFragmentBytes:dst length:f.size atIndex:i];
            } else {
                if (temp) [e setVertexBuffer:temp offset:0 atIndex:i];
                else [e setVertexBytes:dst length:f.size atIndex:i];
            }
        }
    }
    return success;
}
