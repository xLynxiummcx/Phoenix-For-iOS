"""Independent comparison of packaged artifacts against the supplied app."""
from package_ios import *


def verify(original):
    with ZipFile(original) as a, ZipFile(OUTPUT) as b, ZipFile(PACK) as pack:
        assert len(b.namelist()) == len(set(b.namelist()))
        assert set(b.namelist()) - set(a.namelist()) == {APP+LIB}
        for entry in a.infolist():
            name = entry.filename
            if name == EXE or name.startswith(APP+"_CodeSignature/") or name == APP+"embedded.mobileprovision":
                continue
            other = b.getinfo(name)
            assert (entry.CRC,entry.file_size)==(other.CRC,other.file_size),name
        with a.open(EXE) as src, b.open(EXE) as dst:
            assert patch_executable(src.read(49152)) == dst.read(49152)
            while block := src.read(1024*1024):
                assert block == dst.read(len(block))
            assert not dst.read(1)
        assert b.read(APP+LIB)==Path("Phoenix.dylib").read_bytes()
        old = a.read(APP+"data/"+MATERIAL)
        new = pack.read(MATERIAL)
        assert new[new.index(b"Opaque"):] == old[old.index(b"Opaque"):]
        pairs = list(shaders(new))
        assert len(pairs)==16
        for index, (i,start,end,src) in enumerate(pairs):
            assert src.count("cbEye [[user(locn8)]]")==1
            assert src.count("[[user(locn6)]]")==1
            assert src.count("{")==src.count("}")
            if index%2:
                assert "out.cbEye = _mtl_u.ViewPositionAndTime;" in src
            else:
                for token in ["[[texture(14)]]","[[texture(15)]]","cbPos [[position]]","out.bgfx_FragData0 = water;"]:
                    assert src.count(token)==1
        print("Original resources, executable body, embedded library and shader pairs verified.")


if __name__=="__main__":
    verify(Path(sys.argv[1]))
