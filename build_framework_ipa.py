"""Run build.ps1 first. Package an original Minecraft 1.26.71 IPA."""
import plistlib, shutil, subprocess, sys, tempfile
from pathlib import Path
from zipfile import ZipFile
from package_ios import APP, EXE, DIST, MATERIAL, commands, patch_executable
from finish_ipa import finish

from phoenix_framework import VERSION, write_framework

original = Path(sys.argv[1])
DIST.mkdir(exist_ok=True)
output = DIST/f'Phoenix-{VERSION}-1.26.71-resign-required.ipa'
assert original.resolve()!=output.resolve()
framework = 'Frameworks/Phoenix.framework/'
install = b'@rpath/Phoenix.framework/Phoenix'
binary = Path('.cache/Phoenix')
assert any(t==13 and c[24:].rstrip(b'\0')==install for t,c in commands(binary.read_bytes()))
rc = next(Path('.cache/rc').rglob('rcodesign.exe')).resolve()
work = Path(tempfile.mkdtemp(dir='.cache'))
print(work,flush=True)
with ZipFile(original) as z:
    info = plistlib.loads(z.read(APP+'Info.plist'))
    assert info['CFBundleShortVersionString']=='1.26.71' and info['CFBundleExecutable']=='minecraftpe'
    assert APP+'data/'+MATERIAL in z.namelist()
    assert not any(n.startswith(APP+'Frameworks/'+mod) for n in z.namelist()
                   for mod in ('Phoenix','DynamicShadows','CustomBuffers'))
    header = z.open(EXE).read(49152)
    assert any(t==0x8000001c and c[12:].rstrip(b'\0')==b'@executable_path/Frameworks' for t,c in commands(header))
    patched = patch_executable(header,install)
    for n in z.namelist():
        if n.startswith(APP) and not n.startswith(APP+'_CodeSignature/'):
            z.extract(n,work)
with (work/EXE).open('r+b') as f:
    f.write(patched)
folder = work/APP/framework
folder.mkdir()
write_framework(binary,folder)
subprocess.run([rc,'sign',work/APP],check=True)
extra=[APP+framework+n for n in ('Info.plist','_CodeSignature/CodeResources')]
finish(work,original,output=output,lib=framework+'Phoenix',install=install,extra=extra)
