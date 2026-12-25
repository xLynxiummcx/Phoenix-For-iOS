"""Validate only the changed metadata and digests in a directory of shader packs."""
from collections import Counter
from hashlib import sha256
from pathlib import Path
import re,struct,sys,zipfile
from texture_test_helper import apply

def check(raw):
    fixed,count=apply(raw)
    if not count:
        return Counter()
    expected=bytearray(raw)
    stats=Counter()
    for match in re.finditer(rb'SH\x05',raw):
        start=match.start()-1
        if start<12 or raw[start] not in (70,86):continue
        if raw[start-12:start-4]==fixed[start-12:start-4]:
            continue
        end=start+struct.unpack_from('<I',raw,start-4)[0]
        pos=start+10
        entries={}
        for _ in range(struct.unpack_from('<H',raw,start+8)[0]):
            n=raw[pos]
            key=raw[pos+1:pos+1+n]
            pos+=n+1
            entries[key]=pos
            pos+=6
        text=raw[pos+4:pos+4+struct.unpack_from('<I',raw,pos)[0]]
        assert b'#include <metal_stdlib>' in text
        slots=re.findall(rb'(s_\w+) \[\[texture\((\d+)\)\]\]',text)
        assert len(slots)==len(set(slot for _,slot in slots))
        assert any(int(slot) for _,slot in slots)
        for key,slot in slots:
            if key+b'Sampler [[sampler('+slot+b')]]' not in text:
                assert key+b'Sampler [[sampler(' not in text
                ops=re.findall(key+rb'\.(\w+)\(',text)
                assert ops and all(op==b'read' or op.startswith(b'get_') for op in ops)
            assert struct.pack('<I',len(key)-2)+key[2:]+struct.pack('<H',int(slot)) in raw[:start]
            stage=16 if raw[start]==70 else 0
            i=entries[key]
            assert raw[i:i+6]==bytes([stage])+bytes(5)
            struct.pack_into('<BBHH',expected,i,stage+1,0,int(slot),0)
            stats['fragment' if stage else 'vertex']+=1
        expected[start-12:start-4]=sha256(expected[start:end]).digest()[:8]
    assert fixed==expected and sum(stats.values())==count
    assert apply(fixed)==(fixed,0)
    stats['files']=1
    return stats

if __name__=='__main__':
    total=Counter()
    for path in Path(sys.argv[1]).glob('*.mcpack'):
        if not zipfile.is_zipfile(path):continue
        stats=Counter()
        with zipfile.ZipFile(path) as pack:
            for name in pack.namelist():
                if not name.endswith('.material.bin') or 'subpacks/' in name:continue
                raw=pack.read(name)
                if b'#include <metal_stdlib>' not in raw:continue
                stats['checked']+=1
                stats.update(check(raw))
        if stats:
            print(path.name,stats,flush=True)
            total.update(stats)
    print('Total',total)
    assert total['vertex'] and total['fragment']
