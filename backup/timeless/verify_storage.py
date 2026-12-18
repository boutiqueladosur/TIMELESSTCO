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
    buckets = manifest["buckets"]
    if (not isinstance(buckets, list) or
            any(not isinstance(b, str) or not b for b in buckets) or
            len(set(buckets)) != len(buckets)):
        raise ValueError("Invalid bucket list")
    seen = set()
    referenced = set()
    for item in manifest["objects"]:
        checksum = item["sha256"]
        if not isinstance(checksum, str) or not re.fullmatch(r"[0-9a-f]{64}", checksum):
            raise ValueError("Invalid digest")
        if (item["bucket"] not in buckets or not isinstance(item["key"], str)
                or not item["key"] or type(item["size"]) is not int or item["size"] < 0):
            raise ValueError("Invalid object")
        identity = (item["bucket"], item["key"])
        if identity in seen:
            raise ValueError("Duplicate object")
        seen.add(identity)
        referenced.add(checksum)
        blob = root / "blobs" / checksum
        if blob.is_symlink() or not blob.is_file():
            raise ValueError("Invalid blob")
        digest = hashlib.sha256()
        size = 0
        with blob.open("rb") as source:
            for chunk in iter(lambda: source.read(1024 * 1024), b""):
                digest.update(chunk)
                size += len(chunk)
        if digest.hexdigest() != checksum or size != item["size"]:
            raise ValueError("Object integrity failure")
    blob_dir = root / "blobs"
    if blob_dir.is_symlink() or {p.name for p in blob_dir.iterdir()} != referenced:
        raise ValueError("Unreferenced or missing blobs")
    return len(seen)


if __name__ == "__main__":
    print("Verified objects:", verify(sys.argv[1]))
