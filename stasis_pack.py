"""Make a separately importable Project Stasis 2.0.0 iOS terrain binding test."""
import hashlib, json, re, struct, sys, uuid
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

dest=Path('dist/Project-Stasis-Phoenix-Test.mcpack')
def repair(raw):
    data=bytearray(raw)
    patches=0
    for match in re.finditer(rb'FSH\x05',raw):
        start=match.start()
        end=start+struct.unpack_from('<I',raw,start-4)[0]
        assert raw[start-12:start-4]==bytes(8) and end<=len(raw)
        pos=start+10
        records={}
        for _ in range(struct.unpack_from('<H',raw,start+8)[0]):
            size=raw[pos]
            name=raw[pos+1:pos+1+size]
            pos+=1+size
            if raw[pos:pos+6]==b'\x10'+bytes(5) and name.startswith(b's_'):
                records[name]=pos
            pos+=6
        size=struct.unpack_from('<I',raw,pos)[0]
        src=raw[pos+4:pos+4+size]
        assert pos+4+size<=end and b'fragment xlatMtlMain_out' in src
        slots=dict(re.findall(rb'(s_\w+) \[\[texture\((\d+)\)\]\]',src))
        if not slots:
            assert not records
            continue
        assert slots.keys()==records.keys() and slots[b's_MatTexture']==b'1'
        for name,num in slots.items():
            slot=int(num)
            assert name+b'Sampler [[sampler('+num+b')]]' in src
            assert struct.pack('<I',len(name)-2)+name[2:]+struct.pack('<H',slot) in raw[:1200]
            struct.pack_into('<BBHH',data,records[name],17,0,slot,0)
            patches+=1
        data[start-12:start-4]=hashlib.sha256(data[start:end]).digest()[:8]
    assert patches and len(data)==len(raw)
    assert re.findall(rb'#include <metal_stdlib>[^\0]*',raw)==re.findall(rb'#include <metal_stdlib>[^\0]*',data)
    return data,patches

def build(path):
    assert path.resolve()!=dest.resolve()
    total=files=0
    with ZipFile(path) as src:
        manifest=json.loads(src.read('manifest.json'))
        header=manifest['header']
        assert header['name']=='Project Stasis v2.0.0 [iOS]'
        header['name']+=' - Phoenix binding test'
        for entry in [header,*manifest['modules']]:
            entry['uuid']=str(uuid.uuid5(uuid.UUID(entry['uuid']),'phoenix-bindings-v1'))
        with ZipFile(dest.with_suffix('.tmp'),'w',ZIP_DEFLATED) as out:
            for name in src.namelist():
                data=src.read(name)
                if name=='manifest.json':
                    data=json.dumps(manifest,indent=2).encode()
                if name.endswith('/RenderChunk.material.bin'):
                    data,count=repair(data)
                    files+=1
                    total+=count
                out.writestr(name,data)
    with ZipFile(dest.with_suffix('.tmp')) as check:
        assert check.testzip() is None and files==11
    dest.with_suffix('.tmp').replace(dest)
    print(dest,files,'terrain materials,',total,'texture records, Metal sources unchanged')
if __name__=='__main__': build(Path(sys.argv[1]))
