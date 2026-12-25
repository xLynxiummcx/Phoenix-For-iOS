from ctypes import CDLL,CFUNCTYPE,c_void_p,c_uint32,c_size_t,memmove,string_at,create_string_buffer
from pathlib import Path
from zipfile import ZipFile
from hashlib import sha256
digestType=CFUNCTYPE(None,c_void_p,c_uint32,c_void_p)
@digestType
def digest(data,size,out):
    memmove(out,sha256(string_at(data,size)).digest(),32)

patch=CDLL(str(Path('.cache/test_layout.dll').resolve())).correctBindings
patch.argtypes=[c_void_p,c_size_t,digestType]
def apply(data):
    buf=create_string_buffer(data,len(data))
    n=patch(buf,len(data),digest)
    return (buf.raw,n) if n else (data,0)

