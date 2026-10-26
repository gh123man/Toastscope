#!/usr/bin/env python3
"""Export local gallery thermal planes and a provenance manifest; never edit inputs."""
import hashlib
import json
from pathlib import Path
import plistlib
import struct
import sys

PLANE_BYTES = 256 * 192 * 2


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest()


def exact(stream, count):
    data = stream.read(count)
    if len(data) != count:
        raise ValueError('Truncated input')
    return data


def index_gallery(source, output):
    source = source.resolve(strict=True)
    output = output.resolve()
    # Outputs stay separate so indexing can never change the copied gallery.
    if output == source or source in output.parents:
        raise ValueError('Output must be outside the source gallery')
    output.mkdir(parents=True, exist_ok=False)
    items = []
    paths = sorted(source.rglob('*.thermalcapture')) + sorted(source.rglob('*.thermalvideo'))
    for index, path in enumerate(paths):
        if not path.resolve().is_relative_to(source):
            raise ValueError('Source symlink leaves gallery')
        folder = output / f'item-{index:03d}'
        folder.mkdir()
        item = dict(source=str(path.relative_to(source)), sha256=digest(path),
                    directory=folder.name, split='unassigned', sceneGroup=None)
        if path.suffix == '.thermalcapture':
            if path.stat().st_size > 8_000_000:
                raise ValueError('Capture exceeds supported size')
            capture = plistlib.loads(path.read_bytes())
            raw = capture['rawYUYV']
            if capture['version'] not in (1, 2, 3) or len(raw) != 2 * PLANE_BYTES:
                raise ValueError('Unsupported capture')
            (folder / 'temperature-000000.u16le').write_bytes(raw[PLANE_BYTES:])
            item.update(kind='photo', archiveVersion=capture['version'], demo=capture['demo'], frames=1,
                        hasSavedDisplayReconstruction='superSampled' in capture)
            # Saved display reconstructions are intentionally not exported as targets.
        else:
            frames = []
            previous_hash = None
            with path.open('rb') as stream:
                if exact(stream, 8) != b'THERMOV1':
                    raise ValueError('Unsupported recording')
                header_size = struct.unpack('<I', exact(stream, 4))[0]
                if not 0 < header_size <= 2_000_000:
                    raise ValueError('Invalid recording header size')
                header = json.loads(exact(stream, header_size))
                if header['version'] != 1:
                    raise ValueError('Unsupported recording version')
                while prefix := stream.read(4):
                    if len(prefix) != 4:
                        raise ValueError('Incomplete recording; recover in app first')
                    size = struct.unpack('<I', prefix)[0]
                    if not PLANE_BYTES + 12 < size <= PLANE_BYTES + 12 + 65536:
                        raise ValueError('Invalid frame size')
                    record = exact(stream, size)
                    time, settings_size = struct.unpack('<dI', record[:12])
                    if size != PLANE_BYTES + 12 + settings_size or not 0 <= time <= 86400:
                        raise ValueError('Invalid frame layout or time')
                    if frames and time <= frames[-1]['time']:
                        raise ValueError('Non-increasing timestamp')
                    json.loads(record[12:12 + settings_size])
                    plane = record[12 + settings_size:]
                    fingerprint = hashlib.sha256(plane).hexdigest()
                    name = f'temperature-{len(frames):06d}.u16le'
                    (folder / name).write_bytes(plane)
                    frames.append(dict(file=name, time=time, sha256=fingerprint,
                                       repeatedPrevious=fingerprint == previous_hash))
                    previous_hash = fingerprint
                    if len(frames) > 2_160_000:
                        raise ValueError('Frame count exceeds supported limit')
            if not frames:
                raise ValueError('Empty recording')
            (folder / 'frames.json').write_text(json.dumps(frames, indent=2) + '\n')
            item.update(kind='video', demo=header['demo'], frames=len(frames),
                        duration=frames[-1]['time'], repeatedAdjacent=sum(f['repeatedPrevious'] for f in frames))
        items.append(item)
    manifest = dict(version=1, width=256, height=192,
                    encoding='row-major UInt16 little endian; Celsius = word / 64 - 273.15',
                    groundTruth=False, trainingPerformed=False,
                    splitPolicy='Assign by independent scene/session, never by adjacent frames. Exclude demo data and repeated frames from independent training pairs.',
                    items=items)
    (output / 'dataset.json').write_text(json.dumps(manifest, indent=2) + '\n')
    print(f'Indexed {sum(i["kind"] == "photo" for i in items)} photos, '
          f'{sum(i["kind"] == "video" for i in items)} recordings; originals unchanged.')


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit('Usage: ./run.sh --index-gallery COPIED_DOCUMENTS NEW_OUTPUT_DIRECTORY')
    try:
        index_gallery(Path(sys.argv[1]), Path(sys.argv[2]))
    except (OSError, ValueError, KeyError, TypeError, plistlib.InvalidFileException) as error:
        sys.exit(f'Gallery indexing failed; no completed manifest: {error}')
