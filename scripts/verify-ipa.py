#!/usr/bin/env python3
"""Verify a distribution IPA's identity, signature, and declared capabilities."""

import argparse
import plistlib
import subprocess
import tempfile
import zipfile
from pathlib import Path


def accessed_api_types(bundle):
    """The required-reason API categories a bundle's privacy manifest declares; none without a manifest."""
    manifest = bundle / 'PrivacyInfo.xcprivacy'
    if not manifest.exists():
        return set()
    return {entry.get('NSPrivacyAccessedAPIType') for entry in plistlib.loads(manifest.read_bytes()).get('NSPrivacyAccessedAPITypes', [])}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('ipa', type=Path)
    parser.add_argument('--build', required=True)
    args = parser.parse_args()
    expected = plistlib.loads((Path(__file__).resolve().parent.parent / 'Resources/Lifting.entitlements').read_bytes())

    with tempfile.TemporaryDirectory(prefix='torque-ipa-check-') as directory:
        root = Path(directory)
        with zipfile.ZipFile(args.ipa) as archive:
            archive.extractall(root)
        apps = list((root / 'Payload').glob('*.app'))
        if len(apps) != 1:
            raise SystemExit('Expected exactly one application in the IPA.')
        app = apps[0]
        subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
        result = subprocess.run(['codesign', '-d', '--entitlements', ':-', str(app)], capture_output=True, check=True)
        entitlements = plistlib.loads(result.stdout)
        info = plistlib.loads((app / 'Info.plist').read_bytes())
        checks = {
            'bundle identity': info.get('CFBundleIdentifier') == 'local.lifting.app',
            'display name': info.get('CFBundleDisplayName') == 'Setform',
            'build number': info.get('CFBundleVersion') == args.build,
            'distribution signing': entitlements.get('get-task-allow') is False,
        }
        for key, value in expected.items():
            checks[key] = entitlements.get(key) == value
        # The Live Activity extension ships inside the app and must match its version.
        live = app / 'PlugIns' / 'SetformLive.appex'
        live_info = plistlib.loads((live / 'Info.plist').read_bytes()) if live.exists() else {}
        checks['live activities declared'] = info.get('NSSupportsLiveActivities') is True
        checks['live activity extension'] = live_info.get('CFBundleIdentifier') == 'local.lifting.app.live'
        checks['live activity extension build'] = live_info.get('CFBundleVersion') == args.build
        checks['live activity extension point'] = live_info.get('NSExtension', {}).get('NSExtensionPointIdentifier') == 'com.apple.widgetkit-extension'
        # One window: every scene would show the same store, so a second iPad window mirrored the first.
        checks['single window'] = info.get('UIApplicationSceneManifest', {}).get('UIApplicationSupportsMultipleScenes') is False
        # Each binary's bundle declares the required-reason APIs that binary calls.
        checks['app privacy manifest'] = 'NSPrivacyAccessedAPICategoryUserDefaults' in accessed_api_types(app)
        checks['core privacy manifest'] = 'NSPrivacyAccessedAPICategoryFileTimestamp' in accessed_api_types(app / 'Frameworks' / 'LiftingCore.framework')
        failed = [name for name, passed in checks.items() if not passed]
        if failed:
            raise SystemExit('IPA validation failed: ' + ', '.join(failed))
        print(f'Verified Setform build {args.build}: signature, identity, and capabilities.')


if __name__ == '__main__':
    main()
