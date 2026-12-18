import io
import json
from pathlib import Path
import tempfile
import unittest

from storage_backup import copy_storage
from verify_storage import verify


class Body(io.BytesIO):
    def iter_chunks(self, chunk_size):
        while chunk := self.read(chunk_size):
            yield chunk


class FakeS3:
    def list_buckets(self):
        return {"Buckets": [{"Name": "photos"}]}

    def get_paginator(self, name):
        return self

    def paginate(self, Bucket):
        return [{"Contents": [{"Key": "../unsafe.jpg", "Size": 3}]}]

    def get_object(self, Bucket, Key):
        return {"Body": Body(b"abc"), "ContentLength": 3, "ContentType": "image/jpeg"}


class StorageTests(unittest.TestCase):
    def test_copy_and_detect_corruption(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "storage"
            copy_storage(FakeS3(), root)
            self.assertEqual(verify(root), 1)
            manifest = json.loads((root / "manifest.json").read_text())
            blob = root / "blobs" / manifest["objects"][0]["sha256"]
            blob.write_bytes(b"bad")
            with self.assertRaises(ValueError):
                verify(root)

    def test_reject_path_in_digest(self):
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "manifest.json").write_text(json.dumps({
                "version": 1, "buckets": ["p"], "objects": [{"bucket": "p", "key": "k", "sha256": "../x", "size": 1}]
            }))
            with self.assertRaises(ValueError):
                verify(tmp)

    def test_reject_orphan_and_unknown_bucket(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "storage"
            copy_storage(FakeS3(), root)
            orphan = root / "blobs" / "orphan"
            orphan.write_bytes(b"extra")
            with self.assertRaises(ValueError):
                verify(root)
            orphan.unlink()
            manifest = json.loads((root / "manifest.json").read_text())
            manifest["buckets"] = ["other"]
            (root / "manifest.json").write_text(json.dumps(manifest))
            with self.assertRaises(ValueError):
                verify(root)
