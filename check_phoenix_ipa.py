"""Check Phoenix packaging before or after device signing. Does not verify provisioning."""
import sys
from package_ios import ZipFile, plistlib, commands, INSTALL, MATERIAL, u32

def deployment_target(binary):
    (version,) = [u32(cmd,12) for tag,cmd in commands(binary)
                  if tag == 50 and u32(cmd,8)==2]
    return version

with ZipFile(sys.argv[1]) as ipa:
    (info_path,) = [n for n in ipa.namelist() if n.startswith('Payload/')
                    and n.count('/') == 2 and n.endswith('.app/Info.plist')]
    root = info_path[:-len('Info.plist')]
    info = plistlib.loads(ipa.read(info_path))
    print(info['CFBundleIdentifier'], info['CFBundleShortVersionString'],
          'file sharing', info.get('UIFileSharingEnabled', False))
    header = ipa.open(root + info['CFBundleExecutable']).read(49152)
    loads = [cmd[24:].split(b'\0')[0] for tag, cmd in commands(header) if tag == 12]
    framework = root+'Frameworks/Phoenix.framework/'
    dylib = root+'Frameworks/Phoenix.dylib'
    target = b'@rpath/Phoenix.framework/Phoenix'
    direct=b'@executable_path/Frameworks/Phoenix.framework/Phoenix'
    if sum(loads.count(name) for name in (INSTALL,target,direct))!=1:
        sys.exit('Expected exactly one Phoenix load command in the game executable')
    if target in loads or direct in loads:
        if target in loads and not any(t==0x8000001c and c[12:].rstrip(b'\0')==b'@executable_path/Frameworks'
                   for t,c in commands(header)):
            sys.exit('Missing Frameworks search path')
        for n in ('Info.plist','_CodeSignature/CodeResources'):
            if ipa.namelist().count(framework+n)!=1 or not ipa.read(framework+n):
                sys.exit('Incomplete Phoenix.framework: '+n)
        metadata=plistlib.loads(ipa.read(framework+'Info.plist'))
        if metadata.get('CFBundlePackageType')!='FMWK' or metadata.get('CFBundleExecutable')!='Phoenix':
            sys.exit('Incorrect Phoenix.framework metadata')
        path=framework+'Phoenix'
        expected=target
    else:
        path=dylib
        expected=INSTALL
    if ipa.namelist().count(path)!=1 or sum(ipa.namelist().count(n) for n in (dylib,framework+'Phoenix'))!=1:
        sys.exit('Missing or duplicate Phoenix binary')
    lib = ipa.read(path)
    valid_ids=(target,direct) if expected==target else (INSTALL,)
    if not any(t==13 and c[24:].rstrip(b'\0') in valid_ids for t,c in commands(lib)):
        sys.exit('Phoenix install name mismatch')
    for label,binary in [('app',header),('Phoenix',lib)]:
        if not any(t==29 and u32(c,12)>0 for t,c in commands(binary)):
            sys.exit(label+' signature command missing')
    if not any(b'__mod_init_func' in c or b'__init_offsets' in c for t,c in commands(lib) if t==25):
        sys.exit('Phoenix startup initializer missing')
    if b'dsMap.sample(nearestDepth' not in lib:
        sys.exit('Missing embedded shadow shader')
    print(path,'present with startup initializer and shadow shader')
    if b'Phoenix startup 4' in lib:
        if not any(t==25 and b'__objc_nlclslist' in c for t,c in commands(lib)) or b'PhoenixLaunchObserver' not in lib:
            sys.exit('Missing Phoenix main queue fallback')
        print('Phoenix startup fallback present')
        if b'Sky capture missing face input' in lib:
            print('Isolated sky capture pipeline present')
    else:
        print('Earlier Phoenix build without the 3.7.4 startup fallback')
    if b'CustomBuffers.log' not in lib or b'DynamicShadows.log' not in lib:
        sys.exit('Expected merged Phoenix library')
    minimum = deployment_target(header)
    if deployment_target(lib)>minimum:
        sys.exit('Phoenix requires a newer iOS version than the game')
    print('Phoenix linked, deployment targets compatible with iOS', info['MinimumOSVersion'])
    if b'Phoenix compatibility OS=' in lib:
        print('Compatibility build detected')
    if len(sys.argv) > 2:
        with ZipFile(sys.argv[2]) as original:
            from package_ios import APP
            if ipa.read(root+'data/'+MATERIAL) != original.read(APP+'data/'+MATERIAL):
                sys.exit('RenderChunk differs from the supplied original')
            print('Vanilla RenderChunk verified')
