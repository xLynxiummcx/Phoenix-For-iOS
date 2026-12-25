"""Shared Phoenix framework metadata for release and local builds."""
import plistlib
import shutil

VERSION = "v1"


def write_framework(binary, folder):
    shutil.copyfile(binary,folder/'Phoenix')
    (folder/'Info.plist').write_bytes(plistlib.dumps(dict(
        CFBundleExecutable='Phoenix', CFBundleIdentifier='com.phoenix.ios',
        CFBundleName='Phoenix', CFBundlePackageType='FMWK', CFBundleInfoDictionaryVersion='6.0',
        CFBundleVersion='1', CFBundleShortVersionString='1.0.0', MinimumOSVersion='14.0',
        CFBundleSupportedPlatforms=['iPhoneOS']),fmt=plistlib.FMT_BINARY))
