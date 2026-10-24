"""Exercise the actual CLI reader using generated packed-frame fixtures, with no dependencies."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile

binary, source, expected = map(lambda value: Path(value).resolve(), sys.argv[1:])
with tempfile.TemporaryDirectory(prefix="thermal-burst-io-") as temporary:
    root = Path(temporary)
    manifest = json.loads((source / "manifest.json").read_text())
    for frame in manifest["frames"]:
        (root / frame["file"]).write_bytes((source / frame["file"]).read_bytes())
    valid = root / "manifest.json"
    valid.write_text(json.dumps(manifest))
    subprocess.run([str(binary), "--manifest", str(valid), "--output", str(root / "replayed")], check=True)
    actual = (root / "replayed" / "burst-celsius.f32le").read_bytes()
    reference = expected.read_bytes()
    if actual != reference:
        raise AssertionError("Packed-frame replay differs from benchmark reconstruction")
    print("PASS: packed-frame replay is byte-identical")
    for name in ("duplicate", "stale", "missing", "traversal", "truncated", "oversized", "symlink"):
        data = json.loads(json.dumps(manifest))
        if name == "duplicate":
            data["frames"][1]["time"] = data["frames"][0]["time"]
        elif name == "stale":
            data["frames"][1]["time"] = 1
        elif name == "missing":
            data["frames"][1]["sequence"] = 3
        elif name == "traversal":
            data["frames"][0]["file"] = "../outside.yuyv"
        elif name in ("truncated", "oversized"):
            target = root / (name + ".yuyv")
            target.write_bytes(bytes(100 if name == "truncated" else 196609))
            data["frames"][0]["file"] = target.name
        elif name == "symlink":
            target = root / "linked.yuyv"
            target.symlink_to(source / manifest["frames"][0]["file"])
            data["frames"][0]["file"] = target.name
        path = root / (name + ".json")
        path.write_text(json.dumps(data))
        result = subprocess.run([str(binary), "--manifest", str(path), "--output", str(root / ("out-" + name))], capture_output=True, text=True)
        if result.returncode != 1 or "Burst prototype:" not in result.stderr:
            raise AssertionError(f"Expected input rejection: {name}: {result.stdout} {result.stderr}")
        print(f"PASS: manifest rejection: {name}")
    existing = root / "existing"
    existing.mkdir()
    (existing / "keep").write_text("untouched")
    result = subprocess.run([str(binary), "--synthetic", "--output", str(existing)], capture_output=True, text=True)
    if result.returncode != 1 or (existing / "keep").read_text() != "untouched":
        raise AssertionError("Existing output directory was not preserved")
    print("PASS: existing-output preservation")
