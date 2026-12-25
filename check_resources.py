from finish_ipa import fixed, APP, ZipFile, plistlib, hashlib
with ZipFile(fixed) as z:
    resources=plistlib.loads(z.read(APP+'_CodeSignature/CodeResources'))['files2']
    for n,meta in resources.items():
     assert hashlib.sha256(z.read(APP+n)).digest()==meta['hash2'],n
    print('Verified resources',len(resources))
