import base64
import importlib.util
import json
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "connection-kit.py"
if not SCRIPT.exists():
    SCRIPT = Path(__file__).with_name("connection-kit.py")
spec = importlib.util.spec_from_file_location("connection_kit", SCRIPT)
kit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(kit)


class ConnectionKitTests(unittest.TestCase):
    def setUp(self):
        self.account = {"endpoint": "https://sms.example.com:8443/", "read_token": "ab" * 32, "account_id": "synthetic"}

    def test_roundtrip_contains_only_receiver_credentials(self):
        origin, code = kit.connection_code(self.account)
        raw = code.removeprefix(kit.PREFIX)
        data = json.loads(base64.urlsafe_b64decode(raw + "=" * (-len(raw) % 4)))
        self.assertEqual(data, {"endpoint": "https://sms.example.com:8443", "read_token": "ab" * 32})
        self.assertEqual(origin, data["endpoint"])
        self.assertNotIn("=", raw)

    def test_rejects_unsafe_and_ambiguous_origins(self):
        for origin in ("http://sms.example.com", "https://user:pass@sms.example.com", "https://sms.example.com/path", "https://sms.example.com?", "https://sms.example.com#", "https://sms.example.com\\@evil.example", "https://sms.example.com/%2e", "https://sms.example.com\n", "https://sms.example.com:", "https://sms.example.com:0", "https://sms.example.com:65536", "https://-bad.example", "https://sms..example.com", "https://" + "x" * 513):
            with self.subTest(origin=origin), self.assertRaises(ValueError):
                kit.connection_code(self.account, origin)

    def test_rejects_missing_or_invalid_token(self):
        for token in (None, "", "ab" * 31, "g" * 64, "ab" * 32 + "\n", 123):
            with self.subTest(token=token), self.assertRaises(ValueError):
                kit.connection_code({"endpoint": self.account["endpoint"], "read_token": token})

    def test_private_files_no_stdout_credentials_and_no_overwrite(self):
        with tempfile.TemporaryDirectory() as tmp:
            invitation = Path(tmp) / "account.json"
            invitation.write_text(json.dumps(self.account))
            out = Path(tmp) / "private"
            command = [sys.executable, str(SCRIPT), "--invitation", str(invitation), "--out", str(out)]
            result = subprocess.run(command, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertNotIn(self.account["read_token"], result.stdout + result.stderr)
            self.assertNotIn(kit.PREFIX, result.stdout + result.stderr)
            self.assertEqual(stat.S_IMODE(out.stat().st_mode), 0o700)
            code_file = out / "connection.txt"
            self.assertEqual(stat.S_IMODE(code_file.stat().st_mode), 0o600)
            original = code_file.read_bytes()
            retry = subprocess.run(command, capture_output=True, text=True)
            self.assertNotEqual(retry.returncode, 0)
            self.assertEqual(original, code_file.read_bytes())

    def test_existing_symlink_destination_is_not_written(self):
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "public"
            target.mkdir()
            link = Path(tmp) / "link"
            link.symlink_to(target, target_is_directory=True)
            origin, code = kit.connection_code(self.account)
            with self.assertRaises(FileExistsError):
                kit.write_kit(link, origin, code)
            self.assertEqual(list(target.iterdir()), [])

    def test_malformed_invitation_does_not_leak_content(self):
        with tempfile.TemporaryDirectory() as tmp:
            invitation = Path(tmp) / "account.json"
            invitation.write_text('{"read_token":"' + self.account["read_token"])
            result = subprocess.run([sys.executable, str(SCRIPT), "--invitation", str(invitation), "--out", str(Path(tmp) / "out")], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn(self.account["read_token"], result.stdout + result.stderr)
            self.assertFalse((Path(tmp) / "out").exists())


if __name__ == "__main__":
    unittest.main()
