#!/usr/bin/env python3
"""Run the exported APK's menu, compiled scripts and raw assets with a host bridge.

This catches export and cache migration bugs. It does not test an Android GPU or ABI.
"""
import argparse
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys
import uuid
import zipfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('apk', type=Path)
    parser.add_argument('--godot', required=True, type=Path)
    parser.add_argument('--output', type=Path, default=Path('.local/apk-runtime'))
    parser.add_argument('--graphics', action='store_true')
    parser.add_argument('--quality', choices=('lite', 'perf'), default='lite')
    args = parser.parse_args()
    output = args.output.resolve()
    fixture = output / 'exported-project'
    fixture.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(args.apk) as archive:
        for info in archive.infolist():
            if not info.filename.startswith('assets/') or info.is_dir():
                continue
            relative = PurePosixPath(info.filename).relative_to('assets')
            if relative.is_absolute() or '..' in relative.parts:
                raise ValueError('Unsafe APK entry: ' + info.filename)
            destination = fixture.joinpath(*relative.parts)
            destination.parent.mkdir(parents=True, exist_ok=True)
            destination.write_bytes(archive.read(info))
    native_source = Path(__file__).resolve().parents[1] / 'addons/rustyac_physics/bin'
    native_destination = fixture / 'addons/rustyac_physics/bin'
    native_destination.mkdir(parents=True, exist_ok=True)
    libraries = list(native_source.glob('*.dll')) if sys.platform == 'win32' else [native_source / 'librustyac_bridge.linux.x86_64.so']
    for library in libraries:
        shutil.copy2(library, native_destination / library.name)
    profile = 'LinePracticeApkVerify-' + uuid.uuid4().hex
    (fixture / 'override.cfg').write_text(
        '[application]\nconfig/use_custom_user_dir=true\n'
        f'config/custom_user_dir_name="{profile}"\n', encoding='utf-8')
    environment = os.environ.copy()
    environment['AC_ROOT'] = str(output / 'no-external-ac-install')
    results = []
    for scenario in ('cold', 'upgrade'):
        command = [str(args.godot.resolve()), '--path', str(fixture), '--fixed-fps', '60',
                   '--script', 'res://tests/test_mobile_scene.gd']
        if not args.graphics:
            command.append('--headless')
        command += ['--', '--touch-ui', '--quality=' + args.quality]
        if scenario == 'upgrade':
            command.append('--seed-damaged-cache')
        if args.graphics:
            command.append('--capture=' + str(output / f'{scenario}-{args.quality}.png'))
        try:
            process = subprocess.run(command, capture_output=True, text=True, encoding='utf-8',
                                     errors='replace', env=environment, timeout=90)
            log = process.stdout + '\n' + process.stderr
            passed = (process.returncode == 0 and 'MOBILE_SCENE_OK' in log
                      and not re.search(r'(?m)^(SCRIPT ERROR:|ERROR:|.*_FAIL\b)', log))
            exit_code = process.returncode
        except subprocess.TimeoutExpired as error:
            log = f'APK_RUNTIME_FAIL: {scenario} timed out after 90s\n{error}'
            passed, exit_code = False, None
        (output / f'{scenario}.log').write_text(log, encoding='utf-8')
        print(log)
        print(f'APK_RUNTIME_{scenario.upper()} {"PASS" if passed else "FAIL"}')
        results.append({'scenario': scenario, 'passed': passed, 'exit_code': exit_code,
                        'quality': args.quality, 'graphics': args.graphics})
        (output / 'results.json').write_text(json.dumps(results, indent=2), encoding='utf-8')
        if not passed:
            return 1
    print('APK_RUNTIME_OK: exported product starts from menu and recovers damaged caches')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
