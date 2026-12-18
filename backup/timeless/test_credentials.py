import os
from pathlib import Path
import tempfile
import unittest

from prepare_credentials import prepare


class CredentialTests(unittest.TestCase):
    def test_private_files_and_escaping(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "credentials"
            prepare("postgresql://postgres:abc%3Axyz@db.mwfmuzctogvzdttatfbh.supabase.co:5432/postgres", path)
            self.assertEqual((path / "pgpass").stat().st_mode & 0o777, 0o600)
            self.assertIn(r"abc\:xyz", (path / "pgpass").read_text())
            self.assertNotIn("abc", (path / "pg_service.conf").read_text())

    def test_reject_other_project_and_overrides(self):
        for uri in [
            "postgresql://postgres:pass@db.other.supabase.co/postgres",
            "postgresql://postgres:pass@db.mwfmuzctogvzdttatfbh.supabase.co/postgres?host=evil",
            "postgresql://postgres:pass@db.mwfmuzctogvzdttatfbh.supabase.co/postgres?sslmode=disable",
        ]:
            with tempfile.TemporaryDirectory() as tmp:
                with self.assertRaises(ValueError):
                    prepare(uri, Path(tmp) / "credentials")
