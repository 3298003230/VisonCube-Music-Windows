import importlib.util
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace


# Windows 本机测试替换 Linux 专用的锁和权限调用。实际文件替换仍走 os.replace。
if os.name == "nt":
    sys.modules["fcntl"] = SimpleNamespace(flock=lambda *args: None, LOCK_EX=2)
    os.fchmod = lambda *args: None

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("server_transaction", Path(__file__).parents[1] / "内部" / "服务器事务.py")
server = importlib.util.module_from_spec(spec)
spec.loader.exec_module(server)
if os.name == "nt":
    server.fsync_dir = lambda path: None


class Transactions(unittest.TestCase):
    def setUp(self):
        self.working = tempfile.TemporaryDirectory()
        self.addCleanup(self.working.cleanup)
        self.root = Path(self.working.name)
        self.manifest = self.root / "catalog.json"
        self.current = {
            "clients": {
                "music-windows": {"version": "2.13.11", "sha256": "0" * 64, "min_version": "2.13.5", "force_update": False},
                "music-android": {"version": "2.13.11", "sha256": "1" * 64},
                "tv-android": {"version": "1.7.1"},
            }
        }
        self.manifest.write_bytes(server.encode(self.current))
        self.release = {
            "kind": "release", "operation": "read", "path": str(self.manifest),
            "run": "fixture", "entriesKey": "clients", "clients": ["music-windows"],
            "updates": {
                "music-windows": {
                    "version": "2.13.13", "sha256": "2" * 64,
                    "download_url": "https://example.test/2.13.13/setup.exe",
                    "feed_url": "https://example.test/2.13.13/",
                    "asset_path": "2.13.13/setup.exe", "file_name": "setup.exe",
                    "download_base": "https://example.test", "feed_path": "2.13.13",
                }
            },
        }

    def test_release_activation_and_concurrent_unrelated_update_rollback(self):
        check = server.run(self.release)
        self.release.update(expected=check["expected"], operation="activate")
        self.assertTrue(server.run(self.release)["changed"])
        online = server.decode(self.manifest.read_bytes())
        self.assertEqual(online["clients"]["music-windows"]["version"], "2.13.13")
        self.assertEqual(online["clients"]["music-windows"]["min_version"], "2.13.5")
        self.assertFalse(online["clients"]["music-windows"]["force_update"])
        online["clients"]["tv-android"]["version"] = "1.7.2"
        self.manifest.write_bytes(server.encode(online))
        self.release["operation"] = "rollback"
        self.assertTrue(server.run(self.release)["restored"])
        after = server.decode(self.manifest.read_bytes())["clients"]
        self.assertEqual(after["music-windows"], self.current["clients"]["music-windows"])
        self.assertEqual(after["tv-android"]["version"], "1.7.2")

    def test_same_version_with_different_bytes_is_rejected(self):
        self.release.update(operation="activate", expected=server.digest(self.manifest.read_bytes()))
        self.release["updates"]["music-windows"]["version"] = "2.13.11"
        with self.assertRaisesRegex(ValueError, "同版本"):
            server.run(self.release)
        self.assertEqual(server.decode(self.manifest.read_bytes()), self.current)

    def test_changed_catalog_rejects_activation(self):
        self.release.update(operation="activate", expected="3" * 64)
        with self.assertRaisesRegex(ValueError, "预检后"):
            server.run(self.release)
        self.assertEqual(server.decode(self.manifest.read_bytes()), self.current)

    def test_release_read_rejects_missing_backend_feed_path_before_mutation(self):
        self.release["updates"]["music-windows"].pop("feed_path")
        with self.assertRaisesRegex(ValueError, "feed_path"):
            server.run(self.release)
        self.assertEqual(server.decode(self.manifest.read_bytes()), self.current)

    def test_release_read_rejects_stale_download_base_before_mutation(self):
        self.release["updates"]["music-windows"]["download_base"] = "https://other.test"
        with self.assertRaisesRegex(ValueError, "download_base"):
            server.run(self.release)
        self.assertEqual(server.decode(self.manifest.read_bytes()), self.current)

    def source_job(self):
        content_root = self.root / "scripts"
        content_root.mkdir()
        old = b"/* Fixture */\nvoid 1;\n"
        new = b"/* Fixture v2 */\nvoid 2;\n"
        records = []
        for order in range(1, 6):
            script = f"fixture-{order}.js"
            (content_root / script).write_bytes(old)
            records.append({
                "source_id": f"fixture-{order}", "order": order, "revision": 1,
                "name": f"Fixture {order}", "schema_version": 1,
                "version": "1", "sha256": server.digest(old), "max_size": 2097152,
                "content_url": f"https://example.test/api/music-source/{order}", "script": script,
            })
        contents = {**records[0], "schema_version": 1, "sources": records}
        self.manifest.write_bytes(server.encode(contents))
        return {
            "kind": "sources", "operation": "read", "path": str(self.manifest),
            "run": "source-fixture", "contentRoot": str(content_root), "entriesKey": "sources",
            "fileField": "script", "urlTemplate": "",
            "changes": {"fixture-1": {"version": "2", "sha256": server.digest(new), "data": server.base64.b64encode(new).decode("ascii")}},
        }

    def account_job(self):
        directory = self.root / "music-sources"
        directory.mkdir()
        content = b"/* Default source */\nvoid 1;\n"
        (directory / "default.js").write_bytes(content)
        document = {
            "schema_version": 1, "default_source_id": "default",
            "sources": {"default": {
                "name": "Default", "version": "1", "revision": 1,
                "file": "music-sources/default.js", "sha256": server.digest(content),
            }},
            "users": {"17": "default"}, "preserved": {"setting": True},
        }
        self.manifest.write_bytes(server.encode(document))
        return {
            "kind": "sources", "operation": "read", "path": str(self.manifest),
            "run": "account-fixture", "contentRoot": str(self.root),
            "entriesKey": "sources", "fileField": "file", "urlTemplate": "",
            "allowVariableCount": False,
        }

    def account_change(self, operation="update"):
        content = b"/* Updated source */\nvoid 2;\n"
        return {
            "operation": operation, "name": "Updated", "version": "2",
            "sha256": server.digest(content),
            "data": server.base64.b64encode(content).decode("ascii"),
        }

    def test_account_source_read_and_list_preserve_dictionary(self):
        job = self.account_job()
        before = self.manifest.read_bytes()
        read = server.run(job)
        self.assertEqual(read["format"], "account")
        self.assertEqual(len(read["sources"]), 1)
        self.assertTrue(read["sources"][0]["is_default"])
        self.assertEqual(read["sources"][0]["assigned_users"], 1)
        job["operation"] = "list"
        job.pop("contentRoot")
        listed = server.run(job)
        self.assertEqual(listed["sources"][0]["file_name"], "default.js")
        self.assertEqual(self.manifest.read_bytes(), before)

    def test_edited_source_update_creates_pending_without_replacing_current(self):
        job = self.account_job()
        document = server.decode(self.manifest.read_bytes())
        entry = document['sources']['default']
        original = entry['sha256']
        entry.update(source_mode='import', management={'edited': True})
        self.manifest.write_bytes(server.encode(document))
        current = server.run(job)
        job.update(operation='activate', expected=current['expected'], changes={'default': self.account_change()})
        server.run(job)
        after = server.decode(self.manifest.read_bytes())['sources']['default']
        self.assertEqual(after['sha256'], original)
        pending = after['management']['pending']
        self.assertEqual(server.digest((self.root / pending['file']).read_bytes()), pending['sha256'])

    def test_account_update_matches_backend_paths_and_rolls_back(self):
        job = self.account_job()
        before = self.manifest.read_bytes()
        check = server.run(job)
        job.update(operation="activate", expected=check["expected"], changes={"default": self.account_change()})
        result = server.run(job)
        self.assertTrue(result["changed"])
        after = server.decode(self.manifest.read_bytes())
        self.assertIsInstance(after["sources"], dict)
        self.assertEqual(after["default_source_id"], "default")
        self.assertEqual(after["users"], {"17": "default"})
        self.assertEqual(after["preserved"], {"setting": True})
        entry = after["sources"]["default"]
        path = self.manifest.parent / entry["file"]
        self.assertEqual(server.digest(path.read_bytes()), entry["sha256"])
        self.assertNotIn("content_url", entry)
        self.assertEqual(entry["revision"], 2)
        job["operation"] = "rollback"
        self.assertTrue(server.run(job)["restored"])
        self.assertEqual(self.manifest.read_bytes(), before)

    def test_account_add_can_select_default_and_keep_account_assignments(self):
        job = self.account_job()
        before = server.run(job)
        change = self.account_change("add")
        change["make_default"] = True
        job.update(operation="activate", expected=before["expected"], changes={"second": change})
        server.run(job)
        after = server.decode(self.manifest.read_bytes())
        self.assertEqual(after["default_source_id"], "second")
        self.assertEqual(after["users"], {"17": "default"})
        self.assertEqual(len(after["sources"]), 2)
        job.update(operation="read")
        read = server.run(job)
        self.assertEqual(read["sources"][0]["source_id"], "second")
        self.assertTrue(read["sources"][0]["is_default"])

    def test_account_multi_source_activation_is_compatible_with_legacy_assignment(self):
        job = self.account_job()
        job.update(operation="activate", expected=server.digest(self.manifest.read_bytes()), changes={"second": self.account_change("add")})
        server.run(job)
        document = server.decode(self.manifest.read_bytes())
        self.assertEqual(document["default_source_ids"], ["default", "second"])
        self.assertEqual(document["users"], {"17": "default"})
        job.update(operation="list")
        self.assertTrue(all(item["is_enabled"] for item in server.run(job)["sources"]))

    def test_verification_uses_active_order_and_preserves_personal_source_scope(self):
        job = self.account_job()
        job.update(operation="activate", expected=server.digest(self.manifest.read_bytes()),
                   changes={"second": self.account_change("add"), "third": self.account_change("add")})
        server.run(job)
        document = server.decode(self.manifest.read_bytes())
        document["default_source_ids"] = ["default", "third"]
        document["users"]["17"] = "second"
        self.manifest.write_bytes(server.encode(document))
        job["operation"] = "list"
        listed = server.run(job)["sources"]
        self.assertEqual([item["source_id"] for item in listed], ["default", "third", "second"])
        self.assertEqual([item["is_enabled"] for item in listed], [True, True, False])
        job.update(operation="verify", verificationUserId=18)
        self.assertEqual([(item["source_id"], item["order"]) for item in server.run(job)["sources"]], [("default", 1), ("third", 2)])
        job["verificationUserId"] = 17
        self.assertEqual([(item["source_id"], item["order"]) for item in server.run(job)["sources"]], [("second", 1)])
        for invalid in (0, -1, True, "17"):
            job["verificationUserId"] = invalid
            with self.assertRaisesRegex(ValueError, "有效的账号编号"): server.run(job)

    def test_source_transaction_uses_configured_central_backup_and_can_restore(self):
        job = self.account_job()
        before = self.manifest.read_bytes()
        central = self.root / "central-backups"
        job.update(operation="activate", expected=server.digest(before), changes={"default": self.account_change()}, backupRoot=str(central))
        result = server.run(job)
        self.assertEqual(Path(result["backup"]).parent, central)
        self.assertFalse((self.manifest.parent / "backups").exists())
        job["operation"] = "rollback"
        self.assertTrue(server.run(job)["restored"])
        self.assertEqual(self.manifest.read_bytes(), before)

    def test_account_url_provenance_update_is_saved_when_content_is_unchanged(self):
        job = self.account_job()
        change = self.account_change()
        job.update(operation="activate", expected=server.digest(self.manifest.read_bytes()), changes={"default": change})
        server.run(job)
        change.update(origin_kind="url", origin_url="https://example.test/updated.js", origin_filename="updated.js")
        job.update(expected=server.digest(self.manifest.read_bytes()), run="account-provenance")
        server.run(job)
        self.assertEqual(server.decode(self.manifest.read_bytes())["sources"]["default"]["origin_url"], "https://example.test/updated.js")

    def test_account_delete_requires_replacement_and_preserves_users(self):
        job = self.account_job()
        job.update(operation="activate", expected=server.digest(self.manifest.read_bytes()),
                   changes={"second": self.account_change("add")})
        server.run(job)
        before = self.manifest.read_bytes()
        job.update(operation="plan", expected=server.digest(before),
                   changes={"default": {"operation": "remove"}})
        with self.assertRaisesRegex(ValueError, "replacement_id"):
            server.run(job)
        self.assertEqual(self.manifest.read_bytes(), before)
        job.update(operation="activate", run="account-remove",
                   changes={"default": {"operation": "remove", "replacement_id": "second"}})
        server.run(job)
        after = server.decode(self.manifest.read_bytes())
        self.assertEqual(after["default_source_id"], "second")
        self.assertEqual(after["users"], {"17": "second"})
        self.assertNotIn("default", after["sources"])
        job["operation"] = "rollback"
        server.run(job)
        self.assertEqual(self.manifest.read_bytes(), before)

    def test_account_default_selection_and_last_source_protection(self):
        job = self.account_job()
        before = self.manifest.read_bytes()
        job.update(operation="plan", expected=server.digest(before),
                   changes={"default": {"operation": "set_default"}})
        self.assertFalse(server.run(job)["changed"])
        job["changes"] = {"default": {"operation": "remove", "replacement_id": "default"}}
        with self.assertRaisesRegex(ValueError, "至少保留"):
            server.run(job)
        self.assertEqual(self.manifest.read_bytes(), before)

    def test_account_source_rejects_unsafe_path_and_invalid_name(self):
        job = self.account_job()
        document = server.decode(self.manifest.read_bytes())
        document["sources"]["default"]["file"] = "../outside.js"
        self.manifest.write_bytes(server.encode(document))
        with self.assertRaisesRegex(ValueError, "清单目录内"):
            server.run(job)
        document["sources"]["default"]["file"] = "music-sources/default.js"
        self.manifest.write_bytes(server.encode(document))
        job.update(operation="plan", expected=server.digest(self.manifest.read_bytes()),
                   changes={"default": {**self.account_change(), "name": "x" * 65}})
        with self.assertRaisesRegex(ValueError, "64"):
            server.run(job)

    def test_list_current_sources_without_script_directory_or_query_secrets(self):
        job = self.source_job()
        doc = server.decode(self.manifest.read_bytes())
        doc["sources"][0]["script"] = "versions/fixture-1/active.js"
        doc["sources"][0]["content_url"] = "https://example.test/api/active.js?token=secret#private"
        self.manifest.write_bytes(server.encode(doc))
        before = self.manifest.read_bytes()
        job.pop("contentRoot")
        view = server.run({**job, "operation": "list"})
        self.assertEqual(view["expected"], server.digest(before))
        self.assertEqual(len(view["sources"]), 5)
        self.assertEqual(view["sources"][0]["file_name"], "active.js")
        self.assertEqual(view["sources"][0]["download_url"], "https://example.test/api/active.js")
        self.assertNotIn("secret", json.dumps(view))
        self.assertEqual(self.manifest.read_bytes(), before)

    def test_source_partial_update_preserves_other_entries_and_rolls_back(self):
        job = self.source_job()
        before = self.manifest.read_bytes()
        job.update(operation="activate", expected=server.digest(before))
        self.assertTrue(server.run(job)["changed"])
        after = server.decode(self.manifest.read_bytes())
        self.assertEqual(after["revision"], 2)
        self.assertEqual(after["sources"][0]["revision"], 2)
        self.assertEqual(after["sources"][1:], server.decode(before)["sources"][1:])
        self.assertTrue((Path(job["contentRoot"]) / after["script"]).is_file())
        job["operation"] = "rollback"
        self.assertTrue(server.run(job)["restored"])
        self.assertEqual(self.manifest.read_bytes(), before)

    def test_all_five_old_scripts_are_checked(self):
        job = self.source_job()
        (Path(job["contentRoot"]) / "fixture-5.js").write_text("corrupt", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "不匹配 fixture-5"):
            server.run(job)

    def test_source_hash_mismatch_leaves_current_manifest_in_place(self):
        job = self.source_job()
        before = self.manifest.read_bytes()
        job.update(operation="activate", expected=server.digest(before))
        job["changes"]["fixture-1"]["sha256"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "上传哈希"):
            server.run(job)
        self.assertEqual(self.manifest.read_bytes(), before)

    def test_replace_primary_keeps_five_sources_and_other_orders(self):
        job = self.source_job()
        before = self.manifest.read_bytes()
        source = server.decode(before)
        replacement = {**job["changes"]["fixture-1"], "operation": "add", "name": "Replacement"}
        job.update(operation="plan", expected=server.digest(before), urlTemplate="https://example.test/api/music-source/{source_id}",
                   changes={"fixture-1": {"operation": "remove"}, "replacement": replacement})
        plan = server.run(job)
        self.assertTrue(plan["changed"])
        self.assertEqual(len(plan["sources"]), 5)
        self.assertEqual(self.manifest.read_bytes(), before)
        self.assertFalse((Path(job["contentRoot"]) / "versions").exists())
        job["operation"] = "activate"
        self.assertTrue(server.run(job)["changed"])
        after = server.decode(self.manifest.read_bytes())
        self.assertEqual(after["source_id"], "fixture-2")
        self.assertEqual(after["name"], "Fixture 2")
        self.assertEqual(after["sources"][:-1], source["sources"][1:])
        self.assertEqual(after["sources"][-1]["order"], 6)
        self.assertTrue((Path(job["contentRoot"]) / "fixture-1.js").is_file())
        self.assertTrue((Path(job["contentRoot"]) / after["sources"][-1]["script"]).is_file())

    def test_removing_a_source_checks_legacy_client_compatibility(self):
        job = self.source_job()
        before = self.manifest.read_bytes()
        job.update(operation="activate", expected=server.digest(before), changes={"fixture-3": {"operation": "remove"}})
        with self.assertRaisesRegex(ValueError, "恰好 5"):
            server.run(job)
        self.assertEqual(self.manifest.read_bytes(), before)
        job["allowVariableCount"] = True
        self.assertTrue(server.run(job)["changed"])
        after = server.decode(self.manifest.read_bytes())
        self.assertEqual([entry["order"] for entry in after["sources"]], [1, 2, 4, 5])
        job["operation"] = "rollback"
        self.assertTrue(server.run(job)["restored"])
        self.assertEqual(self.manifest.read_bytes(), before)

    def test_new_clients_can_add_a_sixth_source_but_still_need_a_primary(self):
        job = self.source_job()
        before = self.manifest.read_bytes()
        addition = {**job["changes"]["fixture-1"], "operation": "add", "name": "Sixth"}
        job.update(operation="activate", expected=server.digest(before), changes={"sixth": addition},
                   urlTemplate="https://example.test/scripts/{file}")
        with self.assertRaisesRegex(ValueError, "恰好 5"):
            server.run(job)
        job["allowVariableCount"] = True
        self.assertTrue(server.run(job)["changed"])
        after = self.manifest.read_bytes()
        self.assertEqual(len(server.decode(after)["sources"]), 6)
        job.update(run="remove-all-fixture", expected=server.digest(after), changes={
            entry["source_id"]: {"operation": "remove"} for entry in server.decode(after)["sources"]
        })
        with self.assertRaisesRegex(ValueError, "至少保留一个"):
            server.run(job)
        self.assertEqual(self.manifest.read_bytes(), after)

    def test_add_rejects_ids_that_share_a_client_cache_directory(self):
        job = self.source_job()
        before = self.manifest.read_bytes()
        addition = {**job["changes"]["fixture-1"], "operation": "add", "name": "New Source"}
        job.update(operation="activate", expected=server.digest(before), allowVariableCount=True,
                   changes={"new.source": addition, "new_source": addition}, urlTemplate="https://example.test/scripts/{file}")
        with self.assertRaisesRegex(ValueError, "ID 重复"):
            server.run(job)
        self.assertEqual(self.manifest.read_bytes(), before)

    def test_add_after_removal_uses_available_capacity(self):
        job = self.source_job()
        before = self.manifest.read_bytes()
        addition = {**job["changes"]["fixture-1"], "operation": "add", "name": "New Source"}
        job.update(operation="activate", expected=server.digest(before), allowVariableCount=True, changes={"fixture-4": {"operation": "remove"}})
        self.assertTrue(server.run(job)["changed"])
        job.update(run="add-fixture", expected=server.digest(self.manifest.read_bytes()), changes={"new-source": addition},
                   urlTemplate="https://example.test/scripts/{file}")
        self.assertTrue(server.run(job)["changed"])
        after = server.decode(self.manifest.read_bytes())
        self.assertEqual([entry["order"] for entry in after["sources"]], [1, 2, 3, 5, 6])
        self.assertEqual(after["sources"][-1]["source_id"], "new-source")


if __name__ == "__main__":
    unittest.main(verbosity=2)
