from pathlib import Path

src=Path('Buffers.m').read_text()
b=Path('dist/Phoenix.dylib').read_bytes()
for text in ('q.y=src.get_height()-1u-q.y','return src.read(q)','setViewport:',
             'drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:',
             'drawPrimitives:vertexStart:vertexCount:instanceCount:'):
    assert text.encode() in b,text
for token in ('color=snapshot(b,source,r)', 'depth=snapshot(b,z,r)',
              'MTLOriginMake(r.x,r.y,0)', 'MTLSizeMake(r.w,r.h,1)',
              'flipped=flipSnapshot(command,color)', 'cbSameViewport(viewport,lastViewport)',
              'cbFlip(flipMode,slots.color>=0,slots.depth>=0,sky,planes)',
              'source=resolveSnapshot(command,source,NO)', 'z=resolveSnapshot(command,z,YES)',
              'MTLPipelineOptionBufferTypeInfo', 'active.flip && flipped'):
    assert token in src,token
assert 'flipSnapshot(command,depth)' not in src
print('Verified viewport, draw selectors and color-only flip in the build')
