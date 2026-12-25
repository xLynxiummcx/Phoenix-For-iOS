import copy
import hashlib
import json
import plistlib
import re
import shutil
import struct
import sys
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

APP = "Payload/minecraftpe.app/"
EXE = APP + "minecraftpe"
LIB = "Frameworks/Phoenix.dylib"
INSTALL = b"@executable_path/" + LIB.encode()
MATERIAL = "renderer/materials/RenderChunk.material.bin"
DIST = Path("dist")
PACK = DIST / "CustomBuffers-Water.mcpack"
OUTPUT = DIST / "Minecraft-1.26.71-CustomBuffers-resign-required.ipa"


def u32(b, i):
    return struct.unpack_from("<I", b, i)[0]


def commands(b):
    assert u32(b, 0) == 0xfeedfacf and u32(b, 4) == 0x100000c
    i = 32
    for _ in range(u32(b, 16)):
        tag, size = struct.unpack_from("<II", b, i)
        assert size >= 8 and size % 8 == 0
        yield tag, b[i:i+size]
        i += size
    assert i == 32 + u32(b, 20)


def patch_executable(header, install=INSTALL):
    end = 32 + u32(header, 20)
    first = min(u32(c, 120) for tag, c in commands(header)
                if tag == 25 and c[8:15] == b"__TEXT\0")
    assert all(u32(c, 16) == 0 for tag, c in commands(header) if tag == 44)
    assert INSTALL not in header and install not in header
    size = (24 + len(install) + 8) & ~7
    assert end+size <= first and header[end:end+size] == bytes(size)
    cmd = struct.pack("<6I", 12, size, 24, 0, 65536, 65536) + install
    out = bytearray(header)
    out[end:end+size] = cmd.ljust(size, b"\0")
    struct.pack_into("<II", out, 16, u32(header,16)+1, u32(header,20)+size)
    return out


def change_shader(src, fragment):
    assert all(slot not in src for slot in ("locn8)", "locn9)", "[[buffer(13)]]"))
    eye = "    float3 cbLocal [[user(locn9)]];\n    float4 cbEye [[user(locn8)]];\n"
    if not fragment:
        assert "_entryPointOutput_v_worldPos [[user(locn6)]]" in src
        key = "struct xlatMtlMain_out\n{\n"
        assert key in src and "ViewPositionAndTime" in src
        return src.replace(key, key+eye).replace("return out;", "out.cbLocal = in.a_position;\n    out.cbEye = _mtl_u.ViewPositionAndTime;\n    return out;")
    key = "struct xlatMtlMain_in\n{\n"
    assert key in src and "[[position]]" not in src
    src = src.replace(key, key + eye + "    float3 cbWorld [[user(locn6)]];\n")
    assert "[[texture(9)]]" not in src
    args = ("float4 cbPos [[position]], constant float4& NearFar [[buffer(13)]], texturecube<float> s_SkyCube [[texture(9)]], texture2d<float> s_ScreenBuffer [[texture(14)]], "
            "depth2d<float> s_SceneDepthBuffer [[texture(15)]], ")
    src = src.replace("in [[stage_in]], ", "in [[stage_in]], " + args)
    return src.replace("return out;", Path("Water.metal").read_text() + "\n    return out;")


def shaders(data):
    stop = data.index(b"Opaque")
    for match in re.finditer(rb"[FV]SH\x05",data[:stop]):
        i = match.start()
        end = i + u32(data, i-4)
        start = data.index(b"#include <metal_stdlib>", i, end)
        size = u32(data,start-4)
        assert start+size+4+2*data[start+size+1] == end and data[start+size] == 0
        yield i, start, end, data[start:start+size].decode()


def make_pack(data):
    result = bytearray(data)
    entries = list(shaders(data))
    assert len(entries) == 16
    for i, start, end, src in reversed(entries):
        changed = change_shader(src, data[i]==70).encode()
        block = data[i:start-4]+struct.pack("<I",len(changed))+changed+data[start+u32(data,start-4):end]
        result[i-12:end] = hashlib.sha256(block).digest()[:8]+struct.pack("<I",len(block))+block
    assert len(list(shaders(result))) == 16
    assert result.count(b"s_ScreenBuffer [[texture(14)]]") == result.count(b"s_SceneDepthBuffer [[texture(15)]]") == 8
    assert data[data.index(b"Opaque"):] == result[result.index(b"Opaque"):]
    manifest = {"format_version":2,"header":{"name":"CustomBuffers Water for iOS",
        "description":"SkyCube reflections and shoreline foam. Requires Phoenix on 1.26.71. Restart after activation.",
        "uuid":"3442c248-124f-434e-a8c4-bd45e11b66c2","version":[1,2,0],"min_engine_version":[1,26,70]},
        "modules":[{"type":"resources","uuid":"acd78f75-b37f-4629-96a9-36e0f76a97e6","version":[1,2,0]}]}
    with ZipFile(PACK,"w",ZIP_DEFLATED) as z:
        z.writestr("manifest.json",json.dumps(manifest,indent=2))
        z.writestr(MATERIAL,result)
    with ZipFile(PACK) as z:
        assert z.testzip() is None and z.read(MATERIAL)==result
    print("Verified 8 transparent vertex/fragment pairs",flush=True)


def main(path):
    DIST.mkdir(exist_ok=True)
    assert path.resolve()!=OUTPUT.resolve()
    library = Path("Phoenix.dylib").read_bytes()
    assert u32(library,12)==6 and any(tag==13 and c[24:].rstrip(b"\0")==INSTALL for tag,c in commands(library))
    assert b"__mod_init_func" in library or b"__init_offsets" in library
    with ZipFile(path) as source:
        info = plistlib.loads(source.read(APP+"Info.plist"))
        assert (info["CFBundleIdentifier"],info["CFBundleShortVersionString"])==("com.mojang.minecraftpe","1.26.71")
        make_pack(source.read(APP+"data/"+MATERIAL))
        if "--pack-only" in sys.argv: return
        with ZipFile(OUTPUT,"w",ZIP_DEFLATED,compresslevel=1) as dst:
            for item in source.infolist():
                if item.filename.startswith(APP+"_CodeSignature/") or item.filename==APP+"embedded.mobileprovision": continue
                meta = copy.copy(item)
                meta.compress_level=1
                with source.open(item) as reader, dst.open(meta,"w") as writer:
                    if item.filename==EXE:
                        writer.write(patch_executable(reader.read(49152)))
                    shutil.copyfileobj(reader,writer,1024*1024)
            dst.writestr(APP+LIB,library)
    with ZipFile(OUTPUT) as dst:
        assert dst.testzip() is None and dst.read(APP+LIB)==library
        with dst.open(EXE) as f:
            assert sum(tag==12 and c[24:].rstrip(b"\0")==INSTALL for tag,c in commands(f.read(49152)))==1
        print("Verified",len(dst.infolist()),"entries and CustomBuffers load command")


if __name__=="__main__":
    main(Path(sys.argv[1]))

