import unittest

from dump_diagnostics import classify


class DumpDiagnosticsTests(unittest.TestCase):
    def test_known_errors(self):
        cases = {
            "fe_sendauth: no password supplied": "password_not_supplied",
            "FATAL: password authentication failed for user example": "password_authentication_failed",
            "could not connect: Network is unreachable": "network_unreachable",
            "aborting because of server version mismatch": "client_server_version_mismatch",
            "permission denied for table example": "database_permission_denied",
            "could not translate host name": "dns_resolution_failed",
            "could not find service file": "credentials_file_access",
            "unexpected text with secret": "unclassified",
        }
        for raw, expected in cases.items():
            with self.subTest(expected=expected):
                self.assertEqual(classify(raw), expected)


if __name__ == "__main__":
    unittest.main()
