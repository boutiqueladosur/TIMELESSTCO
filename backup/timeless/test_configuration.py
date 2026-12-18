from pathlib import Path
import unittest

from storage_backup import storage_settings


class StorageConfigurationTests(unittest.TestCase):
    def test_workflow_and_python_use_same_names(self):
        root = Path(__file__).resolve().parents[2]
        workflow = (root / ".github/workflows/timeless-backup.yml").read_text()
        values = {
            "TIMELESS_STORAGE_REGION": "region",
            "TIMELESS_STORAGE_ACCESS_KEY_ID": "key",
            "TIMELESS_STORAGE_SECRET_ACCESS_KEY": "secret",
        }
        for name in values:
            self.assertIn(f"{name}: " + "${{ secrets." + name + " }}", workflow)
        self.assertEqual(storage_settings(values), ("region", "key", "secret"))
        with self.assertRaises(ValueError):
            storage_settings({})
