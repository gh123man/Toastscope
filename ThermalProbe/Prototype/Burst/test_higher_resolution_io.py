"""Check the offline 4x CLI against its 24-frame synthetic packed recording."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile

binary, case = (Path(p).resolve() for p in sys.argv[1:])
with tempfile.TemporaryDirectory(prefix="thermal-4x-io-") as temporary:
    root = Path(temporary)
    source = case / "input-burst"
    manifest = json.loads((source / "manifest.json").read_text())
    assert len(manifest["frames"]) == 24
    for entry in manifest["frames"]:
        (root / entry["file"]).write_bytes((source / entry["file"]).read_bytes())
    valid = root / "manifest.json"
    valid.write_text(json.dumps(manifest))
    command = [str(binary), "--higher-resolution", "--manifest", str(valid)]
    subprocess.run(command + ["--output", str(root / "replay")], check=True)
    for name in ("direct-4x", "resized-2x", "bicubic-2x", "support"):
        actual = (root / "replay" / (name + ".f32le")).read_bytes()
        assert len(actual) == 1024 * 768 * 4
        assert actual == (case / (name + ".f32le")).read_bytes(), name
    print("PASS: 24-frame 4x replay is byte-identical, including fallback and support")

    for end in ("0", "25", "nonsense"):
        result = subprocess.run(command + ["--end-frame", end, "--output", str(root / ("bad-" + end))], capture_output=True, text=True)
        assert result.returncode == 1 and "Burst prototype:" in result.stderr
    print("PASS: invalid window selection rejected")

    # Invalid early input must not be ignored just because only a suffix is used.
    invalid = json.loads(json.dumps(manifest))
    invalid["frames"].insert(0, dict(invalid["frames"][0], time=-0.04))
    valid.write_text(json.dumps(invalid))
    result = subprocess.run(command + ["--end-frame", "25", "--output", str(root / "bad-sequence")], capture_output=True, text=True)
    assert result.returncode == 1 and "Discontinuous recording" in result.stderr
    print("PASS: complete recording continuity validated")

    existing = root / "preserved"
    existing.mkdir()
    (existing / "keep").write_text("original")
    result = subprocess.run(command + ["--output", str(existing)], capture_output=True, text=True)
    assert result.returncode == 1 and (existing / "keep").read_text() == "original"
    print("PASS: existing comparison outputs preserved")
