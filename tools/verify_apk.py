#!/usr/bin/env python3
"""Validate the raw bundles in an exported APK, after Godot has transformed resources."""
import argparse
import ast
import hashlib
from pathlib import PurePosixPath
import zipfile

BUNDLES = (
    'car_data/ks_porsche_911_gt3_r_2016',
    'track_data/spa',
    'track_data/spa_visual',
    'track_data/spa_visual_perf',
)


def verify(apk):
    errors = []
    checked = 0
    with zipfile.ZipFile(apk) as archive:
        names = archive.namelist()
        if len(names) != len(set(names)):
            errors.append('Duplicate ZIP entries')
        for folder in BUNDLES:
            prefix = 'assets/' + folder + '/'
            manifest = prefix + 'bundle.cfg'
            if manifest not in names:
                errors.append('Missing inventory: ' + manifest)
                continue
            section = ''
            count = 0
            for line in archive.read(manifest).decode('utf-8-sig').splitlines():
                line = line.strip()
                if line.startswith('['):
                    section = line
                    continue
                if section != '[files]' or not line or line.startswith(';'):
                    continue
                key, value = line.split('=', 1)
                relative = ast.literal_eval(key) if key.startswith('"') else key
                parts = PurePosixPath(relative)
                if parts.is_absolute() or '..' in parts.parts or '\\' in relative:
                    errors.append('Unsafe bundle path: ' + relative)
                    continue
                if relative.endswith(('.import', '.translation')):
                    errors.append('Editor-generated file in inventory: ' + folder + '/' + relative)
                size, digest = ast.literal_eval(value)
                entry = prefix + relative
                if entry not in names:
                    errors.append('Missing raw asset: ' + entry)
                    continue
                content = archive.read(entry)
                if len(content) != size or hashlib.sha256(content).hexdigest() != digest:
                    errors.append('Export changed asset: ' + entry)
                checked += 1
                count += 1
            if not count:
                errors.append('Empty bundle: ' + folder)
            print(f'APK_BUNDLE {folder}: {count} files')
        bridge = 'lib/arm64-v8a/librustyac_bridge.android.arm64.so'
        if bridge not in names:
            errors.append('Missing Android physics extension')
        else:
            native = archive.read(bridge)
            if not native.startswith(b'\x7fELF') or native[4:6] != b'\x02\x01':
                errors.append('Android extension must be a 64-bit little-endian ELF')
            for dependency in (b'libstdc++.so', b'libc++_shared.so'):
                if dependency in native:
                    errors.append('Unbundled native dependency: ' + dependency.decode())
        for entry in ('assets/project.binary', 'assets/.godot/extension_list.cfg',
                      'assets/addons/rustyac_physics/rustyac_physics.gdextension'):
            if entry not in names:
                errors.append('Missing application entry: ' + entry)
    for error in errors:
        print('APK_CONTENT_FAIL: ' + error)
    if errors:
        print(f'APK_CONTENT_FAIL: {len(errors)} errors, {checked} files checked')
        return False
    print(f'APK_CONTENT_OK: {checked} raw assets match their inventories')
    return True


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('apk')
    raise SystemExit(0 if verify(parser.parse_args().apk) else 1)
