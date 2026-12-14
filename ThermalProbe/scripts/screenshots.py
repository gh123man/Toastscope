"""Render the README views in a disposable iPad simulator or verify the committed set."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
PROJECT = ROOT / 'ThermalProbe'
BUILD = PROJECT / '.dist/ScreenshotDerivedData'
HOST = 'ToastscopeScreenshots'
APP = BUILD / f'Build/Products/Debug-iphonesimulator/{HOST}.app'
DEVICE = 'com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M4-8GB'
IMAGES = ('camera.webp', 'gallery.webp')


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def sources():
    paths = [Path(__file__).resolve(), ROOT / 'run.sh', PROJECT / 'project.yml',
             PROJECT / 'scripts/generate_xcodeproj.sh']
    for directory in ('App/Sources', 'App/Assets.xcassets', 'Sources', 'Shared', 'Tools/Screenshots'):
        paths.extend(p for p in (PROJECT / directory).rglob('*')
                     if p.suffix in {'.swift', '.h', '.c', '.metal', '.png', '.json'})
    return {str(p.relative_to(ROOT)): digest(p) for p in sorted(paths)}


def verify(output):
    try:
        saved = json.loads((output / 'screenshots.json').read_text())
        if not isinstance(saved, dict) or saved.get('sources') != sources():
            raise ValueError('UI sources changed')
        if saved.get('images') != {name: digest(output / name) for name in IMAGES}:
            raise ValueError('Screenshot set or checksums changed')
    except (OSError, ValueError) as error:
        raise SystemExit(f'{error}. Run ./run.sh --screenshots and commit the images and manifest.')
    print('Screenshots match the current UI source and image checksums.')


def simctl(*args, timeout=90):
    return subprocess.check_output(['xcrun', 'simctl', *args], text=True, timeout=timeout).strip()


def render(staging):
    device = simctl('create', HOST, DEVICE)
    try:
        simctl('bootstatus', device, '-b', timeout=180)
        simctl('install', device, APP)
        bundle = 'io.opensnek.' + HOST
        subprocess.run(['xcrun', 'simctl', 'launch', '--console', device, bundle, '--demo',
                        '-AppleLanguages', '(en)', '-AppleLocale', 'en_US'],
                       env={**os.environ, 'SIMCTL_CHILD_TZ': 'UTC'}, check=True, timeout=90)
        documents = Path(simctl('get_app_container', device, bundle, 'data')) / 'Documents'
        for name in IMAGES:
            png = documents / Path(name).with_suffix('.png')
            subprocess.run(['cwebp', '-quiet', '-q', '93', '-m', '6', '-sharp_yuv',
                            png, '-o', staging / name], check=True)
    finally:
        simctl('delete', device)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=ROOT / 'docs/media/screenshots')
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--check', action='store_true', help='Check fingerprints without building or booting')
    mode.add_argument('--skip-build', action='store_true', help='Reuse the current simulator host build')
    args = parser.parse_args()
    output = args.output.resolve()
    if args.check:
        verify(output)
        return
    if not shutil.which('cwebp'):
        raise SystemExit('Install cwebp with brew bundle.')
    before = sources()
    stamp = BUILD / 'sources.json'
    if not args.skip_build:
        subprocess.run([PROJECT / 'scripts/generate_xcodeproj.sh'], check=True)
        subprocess.run(['xcodebuild', '-quiet', '-project', PROJECT / 'ThermalProbe.xcodeproj',
                        '-scheme', HOST, '-configuration', 'Debug', '-derivedDataPath', BUILD,
                        '-destination', 'generic/platform=iOS Simulator', 'CODE_SIGNING_ALLOWED=NO',
                        'build'], check=True)
        if sources() != before:
            raise SystemExit('Sources changed during the build. Run ./run.sh --screenshots again.')
        stamp.write_text(json.dumps(before))
    elif not APP.is_dir() or not stamp.exists() or json.loads(stamp.read_text()) != before:
        raise SystemExit('No matching screenshot build. Run ./run.sh --screenshots first.')
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output) as directory:
        staging = Path(directory)
        render(staging)
        if sources() != before:
            raise SystemExit('Sources changed during rendering. Run ./run.sh --screenshots again.')
        record = {'sources': before, 'images': {name: digest(staging / name) for name in IMAGES}}
        (staging / 'screenshots.json').write_text(json.dumps(record, indent=2) + '\n')
        for name in (*IMAGES, 'screenshots.json'):
            (staging / name).replace(output / name)
    verify(output)


if __name__ == '__main__':
    main()
