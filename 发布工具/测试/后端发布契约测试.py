"""用指定的真实后端 release_catalog.py 检查发布工具生成的任务，不复制接口模型。"""
import argparse
import copy
import hashlib
import importlib.util
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

parser = argparse.ArgumentParser()
parser.add_argument("--backend-module", required=True)
parser.add_argument("--job", required=True)
parser.add_argument("--report", required=True)
args = parser.parse_args()
if os.name == "nt":
    sys.modules["fcntl"] = SimpleNamespace(flock=lambda *items: None, LOCK_EX=2)
    os.fchmod = lambda *items: None


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


backend_path = Path(args.backend_module).resolve(strict=True)
backend = load("backend_release_contract", backend_path)
server = load("release_transaction_contract", Path(__file__).parents[1] / "内部" / "服务器事务.py")
if os.name == "nt":
    server.fsync_dir = lambda path: None
generated = json.loads(Path(args.job).read_text(encoding="utf-8-sig"))
evidence = {"backend_module": str(backend_path), "backend_sha256": hashlib.sha256(backend_path.read_bytes()).hexdigest()}


class ContractTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="release-contract-")
        self.addCleanup(self.temporary.cleanup)
        self.catalog = Path(self.temporary.name) / "releases.json"
        self.before = {
            "music-windows": {"version": "2.13.11", "asset_path": "VisonCube/Music/Windows/old.exe", "feed_path": "VisonCube/Music/Windows", "sha256": "0" * 64, "min_version": "2.13.5", "force_update": False},
            "music-android": {"version": "2.13.11", "asset_path": "VisonCube/Music/Android/old.apk", "sha256": "1" * 64},
            "ai-windows": {"version": "2.2.15", "preserve": True},
            "tv-android": {"version": "1.7.1", "preserve": True},
        }
        self.catalog.write_bytes(server.encode(self.before))
        self.job = copy.deepcopy(generated)
        self.job.update(path=str(self.catalog), entriesKey="", run="contract-fixture")

    def activate(self):
        read = server.run(self.job)
        self.assertEqual(server.decode(self.catalog.read_bytes()), self.before)
        self.job.update(operation="activate", expected=read["expected"])
        return server.run(self.job)

    def api(self, client):
        return backend.get_client_release(self.catalog, "https://download.visoncube.cn", client).model_dump()

    def test_legacy_feed_url_only_reproduces_real_backend_mismatch(self):
        document = copy.deepcopy(self.before)
        old_update = copy.deepcopy(self.job["updates"]["music-windows"])
        old_update.pop("feed_path")
        old_update.pop("download_base")
        document["music-windows"].update(old_update)
        self.catalog.write_bytes(server.encode(document))
        actual = self.api("music-windows")
        self.assertEqual(actual["download_url"], old_update["download_url"])
        self.assertNotEqual(actual["feed_url"].rstrip("/"), old_update["feed_url"].rstrip("/"))
        evidence["legacy_api"] = actual

    def test_generated_job_activation_matches_actual_backend_response(self):
        self.assertTrue(self.activate()["changed"])
        responses = {}
        for client, expected in self.job["updates"].items():
            actual = self.api(client)
            for field in ("version", "file_name", "download_url"):
                self.assertEqual(actual[field], expected[field])
            self.assertEqual(actual["sha256"].lower(), expected["sha256"])
            if client == "music-windows":
                self.assertEqual(actual["feed_url"].rstrip("/"), expected["feed_url"].rstrip("/"))
            responses[client] = actual
        after = server.decode(self.catalog.read_bytes())
        for client in ("ai-windows", "tv-android"):
            self.assertEqual(after[client], self.before[client])
        self.assertEqual(after["music-windows"]["min_version"], "2.13.5")
        self.assertFalse(after["music-windows"]["force_update"])
        evidence["fixed_api"] = responses

    def test_rollback_restores_feed_and_preserves_concurrent_other_product(self):
        self.activate()
        document = server.decode(self.catalog.read_bytes())
        document["ai-windows"]["version"] = "2.2.16"
        self.catalog.write_bytes(server.encode(document))
        self.job["operation"] = "rollback"
        self.assertTrue(server.run(self.job)["restored"])
        actual = server.decode(self.catalog.read_bytes())
        for client in self.job["clients"]:
            self.assertEqual(actual[client], self.before[client])
        self.assertEqual(actual["ai-windows"]["version"], "2.2.16")

    def test_missing_feed_path_stops_during_read_without_mutation(self):
        self.job["updates"]["music-windows"].pop("feed_path")
        with self.assertRaisesRegex(ValueError, "feed_path"):
            server.run(self.job)
        self.assertEqual(server.decode(self.catalog.read_bytes()), self.before)

    def test_old_common_feed_path_is_rejected_before_upload(self):
        self.job["updates"]["music-windows"]["feed_path"] = "VisonCube/Music/Windows"
        with self.assertRaisesRegex(ValueError, "feed_path"):
            server.run(self.job)

    def test_wrong_download_base_is_rejected_before_upload(self):
        self.job["updates"]["music-windows"]["download_base"] = "https://download.sjmf.xyz"
        with self.assertRaisesRegex(ValueError, "download_base"):
            server.run(self.job)

    def test_same_metadata_retry_does_not_rewrite_catalog(self):
        self.activate()
        before = self.catalog.read_bytes()
        self.job["run"] = "contract-retry"
        self.job["expected"] = server.digest(before)
        self.assertFalse(server.run(self.job)["changed"])
        self.assertEqual(self.catalog.read_bytes(), before)


suite = unittest.defaultTestLoader.loadTestsFromTestCase(ContractTests)
result = unittest.TextTestRunner(verbosity=2).run(suite)
evidence.update(tests=result.testsRun, success=result.wasSuccessful())
Path(args.report).write_text(json.dumps(evidence, ensure_ascii=False, indent=2), encoding="utf-8")
raise SystemExit(0 if result.wasSuccessful() else 1)
