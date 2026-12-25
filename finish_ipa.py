from package_ios import *
from zipfile import ZipInfo

fixed = DIST/'CustomBuffers-1.26.71-v2.ipa'

def check_code(b):
    off = next(u32(c,8) for tag,c in commands(b) if tag==29)
    magic,length,n = struct.unpack_from('>3I',b,off)
    assert magic==0xfade0cc0 and off+length<=len(b)
    cd = off+struct.unpack_from('>I',b,off+16)[0]
    magic,size,version,flags,h,ident,special,pages,limit,width,kind,_,power=struct.unpack_from('>9I4B',b,cd)
    assert magic==0xfade0c02 and limit==off and flags&2
    digest={1:hashlib.sha1,2:hashlib.sha256,3:hashlib.sha256,4:hashlib.sha384}[kind]
    step=1<<power
    assert pages==(off+step-1)//step
    for j in range(pages):
        pos=cd+h+j*width
        assert digest(b[j*step:min(off,(j+1)*step)]).digest()[:width]==b[pos:pos+width],j
    return pages

def finish(work,original,*,output=None,lib=LIB,install=INSTALL,extra=()):
    output=output or fixed
    with ZipFile(original) as src, ZipFile(output,'w',ZIP_DEFLATED,compresslevel=6) as dst:
        names=[n for n in src.namelist() if n.startswith('Payload/')]
        names.extend([APP+lib,*extra])
        assert len(names)==len(set(names))
        binaries={EXE,APP+lib}
        for n in names:
            if n.endswith('.dylib'): binaries.add(n)
            if n.endswith('/Info.plist'):
                binaries.add(n[:-10]+plistlib.loads((work/n).read_bytes())['CFBundleExecutable'])
        print('Signing checks',flush=True)
        for n in sorted(binaries):
            print(n,check_code((work/n).read_bytes()),flush=True)
        for n in names:
            info=ZipInfo(n,(2026,12,18,12,0,0))
            info.create_system=3
            if n.endswith('/'):
                dst.mkdir(info.filename,mode=0o755)
                continue
            info.external_attr=(0o100755 if n in binaries else 0o100644)<<16
            changed=n in binaries or '/_CodeSignature/' in n or n in extra
            data=(work/n).read_bytes() if changed else src.read(n)
            method=ZIP_DEFLATED if changed else src.getinfo(n).compress_type
            dst.writestr(info,data,compress_type=method,compresslevel=6 if method else None)
    with ZipFile(output) as z:
        assert z.testzip() is None
        for n in binaries:
            assert z.read(n)==(work/n).read_bytes()
            assert (z.getinfo(n).external_attr>>16)==0o100755
        assert sum(t==12 and c[24:].rstrip(b'\0')==install for t,c in commands(z.open(EXE).read(49152)))==1
        print('Verified',len(z.namelist()),'entries',hashlib.file_digest(output.open('rb'),'sha256').hexdigest())

if __name__=='__main__':
    finish(Path(sys.argv[1]),Path(sys.argv[2]))
