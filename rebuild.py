from package_ios import *
import subprocess, tempfile
from finish_ipa import finish
original=Path(sys.argv[1])

rc=next(Path('.cache/rc').rglob('rcodesign.exe')).resolve()
work=Path(tempfile.mkdtemp(dir='.cache'))
print(work,flush=True)
app=work/APP
with ZipFile(original) as z:
 assert plistlib.loads(z.read(APP+'Info.plist'))['CFBundleShortVersionString']=='1.26.71'
 make_pack(z.read(APP+'data/'+MATERIAL))
 for n in z.namelist():
  if n.startswith(APP) and not n.startswith(APP+'_CodeSignature/'):
   z.extract(n,work)
with (work/EXE).open('r+b') as f:
 h=patch_executable(f.read(49152))
 f.seek(0)
 f.write(h)
shutil.copyfile('Phoenix.dylib',app/LIB)
subprocess.run([rc,'sign',app],check=True)

finish(work,original)
