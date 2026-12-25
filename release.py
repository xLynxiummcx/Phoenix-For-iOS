"""Build a standalone GitHub release from the linked Phoenix binary."""
import hashlib
import shutil
import sys
from finish_ipa import check_code
from package_ios import commands
import subprocess
import tempfile
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

from phoenix_framework import VERSION, write_framework

output = Path("dist/release") / f"Phoenix-{VERSION}-iOS.zip"
output.parent.mkdir(parents=True, exist_ok=True)
rc = next(Path(".cache/rc").rglob("rcodesign.exe")).resolve()
with tempfile.TemporaryDirectory(dir=".cache") as work:
    folder = Path(work) / "Phoenix.framework"
    folder.mkdir()
    write_framework(Path(".cache/Phoenix"), folder)
    subprocess.run([rc, "sign", folder], check=True)
    dylib = Path(work) / "Phoenix.dylib"
    shutil.copyfile("Phoenix.dylib", dylib)
    subprocess.run([rc, "sign", "--binary-identifier", "com.phoenix.ios", dylib], check=True)
    subprocess.run([sys.executable, "test_dylib.py", dylib], check=True)
    files = {"Phoenix.framework/" + name: (folder / name).read_bytes() for name in
             ("Info.plist", "Phoenix", "_CodeSignature/CodeResources")}

    files["Phoenix.dylib"] = dylib.read_bytes()
    framework = files["Phoenix.framework/Phoenix"]
    check_code(framework)
    if not any(t == 13 and c[24:].rstrip(bytes(1)) == b"@rpath/Phoenix.framework/Phoenix"
               for t, c in commands(framework)):
        sys.exit("Incorrect framework install name")

with ZipFile(output, "w", ZIP_DEFLATED) as archive:
    for name, data in files.items():
        entry = ZipInfo(name)
        entry.create_system = 3
        entry.external_attr = (0o100755 if name in ("Phoenix.framework/Phoenix", "Phoenix.dylib") else 0o100644) << 16
        archive.writestr(entry, data, compress_type=ZIP_DEFLATED)
    for name in ("README.md", "BUILD.md", "SHADERS.md", "RELEASE.md", "LICENSE",
                 "DynamicShadowsIOS/LICENSE", "DynamicShadowsIOS/README.md",
                 "fishhook.c", "fishhook.h", "check_phoenix_ipa.py", "package_ios.py",
                 "CustomBuffers11.ini", "DynamicShadowsIOS/DynamicShadows.ini"):
        archive.write(name)
with ZipFile(output) as archive:
    if archive.testzip() is not None:
        sys.exit("Archive failed CRC verification")
digest = hashlib.sha256(output.read_bytes()).hexdigest()
output.with_suffix(".zip.sha256").write_text(f"{digest}  {output.name}\n", encoding="ascii")
print(output, digest)


