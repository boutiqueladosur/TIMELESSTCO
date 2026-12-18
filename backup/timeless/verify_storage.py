"""Verify a local Storage backup without writing to any remote service."""
import hashlib
import json
from pathlib import Path
import re
import sys


def verify(root):
    root = Path(root)
    manifest = json.loads((root / "manifest.json").read_text(encoding="utf-8"))
    if manifest["version"] != 1:
        raise ValueError("Unsupported manifest")
    seen = set()
    for item in manifest["objects"]:
        checksum = item["sha256"]
        if not re.fullmatch(r"[0-9a-f]{64}", checksum):
            raise ValueError("Invalid digest")
        identity = (item["bucket"], item["key"])
        if identity in seen:
            raise ValueError("Duplicate object")
        seen.add(identity)
        digest = hashlib.sha256()
        size = 0
        with (root / "blobs" / checksum).open("rb") as source:
            for chunk in iter(lambda: source.read(1024 * 1024), b""):
                digest.update(chunk)
                size += len(chunk)
        if digest.hexdigest() != checksum or size != item["size"]:
            raise ValueError("Object integrity failure")
    return len(seen)


if __name__ == "__main__":
    print("Verified objects:", verify(sys.argv[1]))
