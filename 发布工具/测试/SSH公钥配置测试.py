import importlib.util
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("ssh_setup", Path(__file__).resolve().parents[1] / "内部" / "配置服务器公钥.py")
setup = importlib.util.module_from_spec(spec)
spec.loader.exec_module(setup)
import functools
setup.PUBLIC_KEY = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMg56A4pi+81gCB3JInMbWr9e7WrxCulslMaab4gumyF VisonCube-Codex-20261001"
setup.configure = functools.partial(setup.configure, public_key=setup.PUBLIC_KEY, expected_fingerprint="SHA256:Wcu+FeTxy19keR6Phu9hSjN2mKv+cQqR/kmtwTlGcOs")


class SetupTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="visoncube-key-test-")
        self.home = Path(self.temporary.name)
        self.uid = self.home.stat().st_uid
        if os.name == "posix":
            self.home.chmod(0o700)

    def tearDown(self):
        self.temporary.cleanup()

    def test_read_only_does_not_create_files(self):
        self.assertFalse(setup.configure(self.home, self.uid)["present"])
        self.assertFalse((self.home / ".ssh").exists())

    def test_private_key_text_is_rejected_without_write(self):
        with self.assertRaisesRegex(ValueError, "有效 SSH 公钥"):
            setup.configure(self.home, self.uid, True, public_key="-----BEGIN OPENSSH PRIVATE KEY-----")
        self.assertFalse((self.home / ".ssh").exists())

    def test_algorithm_mismatch_is_rejected_without_write(self):
        with self.assertRaisesRegex(ValueError, "类型与实际内容不符"):
            setup.configure(self.home, self.uid, True, public_key=setup.PUBLIC_KEY.replace("ssh-ed25519 ", "ssh-rsa "))
        self.assertFalse((self.home / ".ssh").exists())

    def test_add_and_repeat_preserve_exact_bytes(self):
        first = setup.configure(self.home, self.uid, True)
        auth = self.home / ".ssh/authorized_keys"
        before = auth.read_bytes()
        second = setup.configure(self.home, self.uid, True)
        self.assertTrue(first["added"])
        self.assertFalse(second["added"])
        self.assertEqual(auth.read_bytes(), before)
        self.assertEqual(before, setup.PUBLIC_KEY.encode() + b"\n")

    def test_existing_other_key_without_newline_is_preserved(self):
        folder = self.home / ".ssh"
        folder.mkdir()
        auth = folder / "authorized_keys"
        old = b"ssh-ed25519 AAAAexisting OtherComputer"
        auth.write_bytes(old)
        setup.configure(self.home, self.uid, True)
        self.assertEqual(auth.read_bytes(), old + b"\n" + setup.PUBLIC_KEY.encode() + b"\n")

    def test_restricted_existing_key_is_not_added_again(self):
        folder = self.home / ".ssh"
        folder.mkdir()
        auth = folder / "authorized_keys"
        old = ('from="192.0.2.5" ' + setup.PUBLIC_KEY + "\n").encode()
        auth.write_bytes(old)
        result = setup.configure(self.home, self.uid, True)
        self.assertTrue(result["present"])
        self.assertFalse(result["added"])
        self.assertEqual(auth.read_bytes(), old)

    def test_wrong_owner_stops_before_creating(self):
        with self.assertRaisesRegex(ValueError, "所有者"):
            setup.configure(self.home, self.uid + 1, True)
        self.assertFalse((self.home / ".ssh").exists())

    def test_symbolic_link_guard(self):
        folder = self.home / ".ssh"
        with patch.object(type(self.home), "is_symlink", lambda current: current == folder):
            with self.assertRaisesRegex(ValueError, "符号链接"):
                setup.configure(self.home, self.uid, True)
        self.assertFalse(folder.exists())

    def test_wrong_path_type_stops(self):
        (self.home / ".ssh").write_bytes(b"fixture")
        with self.assertRaisesRegex(ValueError, "路径类型"):
            setup.configure(self.home, self.uid, True)

    def test_fingerprint_tampering_stops_without_write(self):
        with self.assertRaisesRegex(ValueError, "指纹不符"):

            setup.configure(self.home, self.uid, True, expected_fingerprint="SHA256:wrong")
        self.assertFalse((self.home / ".ssh").exists())


if __name__ == "__main__":
    unittest.main(verbosity=2)
