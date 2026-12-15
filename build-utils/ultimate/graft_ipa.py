#!/usr/bin/env python3
"""Put a newly compiled App.framework into the original RewindBox IPA.

Every RewindBox Ultimate change is Dart code or an asset, and both live in
Frameworks/App.framework. The native engines, plugins, entitlements and the
Flutter engine of the published build are kept byte for byte.

The script refuses a framework that the kept Flutter engine could not load.
It does not sign for a device: iLoader does that at installation.
"""
import argparse
import hashlib
import json
import os
import plistlib
import re
import sys
import zipfile

BASE_SHA256 = 'bc640a83a01de8a623c16fb0b5977edf16ac6010b61c9c2489ae334d3db3c0d7'
ORIGINAL_ID = 'com.neogamelab.neostation'
APP = 'Payload/NeoStation.app/'
EXTENSION_INFO = re.compile(re.escape(APP) + r'PlugIns/[^/]+\.appex/Info\.plist')
FRAMEWORK = APP + 'Frameworks/App.framework/'
# Snapshot hash and the compiler features the engine compares at start.
SNAPSHOT = re.compile(rb'[0-9a-f]{32}product [a-z0-9_ -]{20,300}')
QUERY_SCHEMES = ('steamlink', 'steam')


def digest(path):
    value = hashlib.sha256()
    with open(path, 'rb') as stream:
        for block in iter(lambda: stream.read(1 << 20), b''):
            value.update(block)
    return value.hexdigest()


def snapshot(data, name):
    found = set(SNAPSHOT.findall(data))
    if len(found) != 1:
        sys.exit(f'{name}: expected one Dart snapshot header, found {len(found)}.')
    return found.pop().decode()


def native_assets(text):
    return json.loads(text).get('native-assets', {})


def new_files(framework):
    """App and flutter_assets only; Info.plist stays the original one."""
    files = {'App': os.path.join(framework, 'App')}
    root = os.path.join(framework, 'flutter_assets')
    for folder, _, names in os.walk(root):
        for name in names:
            path = os.path.join(folder, name)
            files['flutter_assets/' + os.path.relpath(path, root).replace(os.sep, '/')] = path
    return files


def edit_info(data, args):
    info = plistlib.loads(data)
    if info.get('CFBundleIdentifier') != ORIGINAL_ID:
        sys.exit('The base IPA does not have the original identity.')
    schemes = info.setdefault('LSApplicationQueriesSchemes', [])
    schemes.extend(scheme for scheme in QUERY_SCHEMES if scheme not in schemes)
    if args.mode != 'upgrade':
        info['CFBundleIdentifier'] = args.test_id
        info['CFBundleDisplayName'] = args.test_name
        # Two installed apps must not answer the same address.
        for entry in info.get('CFBundleURLTypes', []):
            entry['CFBundleURLName'] = args.test_id
            entry['CFBundleURLSchemes'] = [
                scheme + '-ultimate-test' for scheme in entry.get('CFBundleURLSchemes', [])
            ]
    return plistlib.dumps(info, fmt=plistlib.FMT_BINARY)


def edit_extension(data, args):
    """iOS installs an extension only below the identity of its app. The app
    finds its helpers from its own identity, so the prefix can change."""
    info = plistlib.loads(data)
    identity = info['CFBundleIdentifier']
    if not identity.startswith(ORIGINAL_ID + '.'):
        sys.exit('Unexpected extension identity: ' + identity)
    info['CFBundleIdentifier'] = args.test_id + identity[len(ORIGINAL_ID):]
    return plistlib.dumps(info, fmt=plistlib.FMT_BINARY)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--base', required=True, help='original RewindBox 0.0.11 IPA')
    parser.add_argument('--framework', required=True, help='new App.framework')
    parser.add_argument('--output', required=True)
    parser.add_argument('--mode', choices=('test-lite', 'test', 'upgrade'), required=True)
    parser.add_argument('--test-id', default='com.rewindbox.ultimate.test')
    parser.add_argument('--test-name', default='RewindBox Test')
    args = parser.parse_args()
    if args.mode != 'upgrade' and args.test_id == ORIGINAL_ID:
        sys.exit('The test build needs its own identity.')
    if digest(args.base) != BASE_SHA256:
        sys.exit('The base IPA is not the published RewindBox 0.0.11 (Build 721).')

    files = new_files(args.framework)
    for required in ('App', 'flutter_assets/AssetManifest.bin', 'flutter_assets/FontManifest.json',
                     'flutter_assets/NativeAssetsManifest.json', 'flutter_assets/assets/systems/ios.json'):
        if required not in files:
            sys.exit('The new framework has no ' + required)
    with open(files['App'], 'rb') as stream:
        new_header = snapshot(stream.read(), 'new App')

    with zipfile.ZipFile(args.base) as base:
        old_header = snapshot(base.read(FRAMEWORK + 'App'), 'original App')
        if old_header != new_header:
            sys.exit('The new code was compiled for another Flutter engine.\n'
                     f'  original: {old_header}\n  new:      {new_header}')
        with open(files['flutter_assets/NativeAssetsManifest.json'], encoding='utf-8') as stream:
            if native_assets(stream.read()) != native_assets(
                    base.read(FRAMEWORK + 'flutter_assets/NativeAssetsManifest.json')):
                sys.exit('The native libraries expected by the new code changed.')

        kept = replaced = 0
        edited = set()
        dropped = set()
        partial = args.output + '.part'
        with zipfile.ZipFile(partial, 'w', zipfile.ZIP_DEFLATED, compresslevel=6) as target:
            for entry in base.infolist():
                name = entry.filename
                if name.startswith(FRAMEWORK):
                    inside = name[len(FRAMEWORK):]
                    # The old seal does not match the new content.
                    if inside.startswith(('flutter_assets', '_CodeSignature')) or inside == 'App':
                        continue
                # test-lite: one App ID instead of eight, without the helpers
                # that the PS2, PS3, Switch, GameCube and Wii engines need.
                if args.mode == 'test-lite' and name.startswith(APP + 'PlugIns/'):
                    dropped.add(name)
                    continue
                data = base.read(entry)
                if name == APP + 'Info.plist':
                    data = edit_info(data, args)
                    edited.add(name)
                    replaced += 1
                elif args.mode == 'test' and EXTENSION_INFO.fullmatch(name):
                    data = edit_extension(data, args)
                    edited.add(name)
                    replaced += 1
                else:
                    kept += 1
                target.writestr(entry, data, zipfile.ZIP_DEFLATED)
            mode = base.getinfo(FRAMEWORK + 'App').external_attr
            for inside, path in sorted(files.items()):
                info = zipfile.ZipInfo(FRAMEWORK + inside, (2026, 1, 1, 0, 0, 0))
                info.create_system = 3
                info.external_attr = mode if inside == 'App' else 0o100644 << 16
                with open(path, 'rb') as stream:
                    target.writestr(info, stream.read(), zipfile.ZIP_DEFLATED)
                replaced += 1

    with zipfile.ZipFile(args.base) as base, zipfile.ZipFile(partial) as result:
        if result.testzip() is not None:
            sys.exit('The written IPA is damaged.')
        before = {entry.filename: entry.CRC for entry in base.infolist()}
        after = {entry.filename: entry.CRC for entry in result.infolist()}
        for name, crc in before.items():
            if name.startswith(FRAMEWORK) or name in edited | dropped:
                continue
            if after.get(name) != crc:
                sys.exit('Changed by accident: ' + name)
    os.replace(partial, args.output)
    print(json.dumps({
        'mode': args.mode,
        'identity': ORIGINAL_ID if args.mode == 'upgrade' else args.test_id,
        'snapshot': new_header.split()[0],
        'entriesKept': kept,
        'entriesWritten': replaced,
        'entriesDropped': len(dropped),
        'bytes': os.path.getsize(args.output),
        'sha256': digest(args.output),
    }, indent=2))


if __name__ == '__main__':
    main()
