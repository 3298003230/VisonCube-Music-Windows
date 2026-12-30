import base64
import copy
import fcntl
import hashlib
import json
import os
import re
import stat
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path, PurePosixPath
from urllib.parse import quote, urlsplit, urlunsplit


CLIENTS = {"music-windows", "music-android"}
RELEASE_FIELDS = {
    "version", "display_version", "asset_path", "file_name", "download_url",
    "feed_url", "feed_path", "download_base", "sha256", "changelog", "published_at",
}
SOURCE_FIELDS = ("name", "version", "revision", "sha256", "max_size", "content_url", "updated_at")
LEGACY_SOURCE_COUNT = 5


def digest(data):
    return hashlib.sha256(data).hexdigest()


def encode(value):
    return (json.dumps(value, ensure_ascii=False, indent=2) + "\n").encode("utf-8")


def decode(data):
    return json.loads(data.decode("utf-8-sig"))


def fsync_dir(path):
    fd = os.open(path, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def atomic_write(path, data, mode):
    fd, name = tempfile.mkstemp(prefix=f".{path.name}-", dir=path.parent)
    temporary = Path(name)
    try:
        with os.fdopen(fd, "wb") as target:
            target.write(data)
            target.flush()
            os.fchmod(target.fileno(), mode)
            os.fsync(target.fileno())
        os.replace(temporary, path)
        fsync_dir(path.parent)
    finally:
        temporary.unlink(missing_ok=True)


def manifest_path(value):
    path = Path(value)
    if not path.is_absolute() or path.is_symlink() or not path.is_file():
        raise ValueError("请配置实际使用的绝对清单文件路径。")
    return path.resolve(strict=True)


def child_path(root, value):
    path = (root / value).resolve()
    if path == root or root not in path.parents:
        raise ValueError("音源文件路径超出配置目录。")
    return path


def safe_name(value):
    if not isinstance(value, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]{0,149}", value):
        raise ValueError("发布批次或源 ID 不符合文件名规则。")
    return value


def https_url(value):
    url = urlsplit(value)
    if url.scheme != "https" or not url.hostname or url.username or url.password or url.fragment:
        raise ValueError("清单中存在无效 HTTPS 地址。")
    return value


def entries(document, key):
    for part in key.split(".") if key else ():
        document = document[part]
    return document


def release_records(document, key, names):
    records = entries(document, key)
    if not isinstance(records, dict) or not names or not names <= CLIENTS:
        raise ValueError("清单排列与配置不符，或目标超出 Music 发布范围。")
    for name in names:
        if not isinstance(records.get(name), dict):
            raise ValueError(f"找不到已有发布条目 {name}。")
    return records


def version_tuple(value):
    if not isinstance(value, str) or not re.fullmatch(r"(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)", value):
        raise ValueError("发布版本号不符合 X.Y.Z 格式。")
    return tuple(map(int, value.split(".")))


def plan_releases(job, document):
    updates = job["updates"]
    records = release_records(document, job["entriesKey"], set(updates))
    before = {key: copy.deepcopy(records[key]) for key in updates}
    for name, update in updates.items():
        if set(update) - RELEASE_FIELDS or not re.fullmatch(r"[0-9a-f]{64}", update["sha256"]):
            raise ValueError(f"发布字段或校验值无效 {name}。")
        if version_tuple(update["version"]) < version_tuple(records[name]["version"]):
            raise ValueError(f"拒绝将 {name} 降到较旧版本。")
        https_url(update["download_url"])
        base = https_url(update.get("download_base", "")).rstrip("/")
        asset = PurePosixPath(update.get("asset_path", ""))
        if not str(asset) or str(asset) == "." or asset.is_absolute() or ".." in asset.parts or "\\" in str(asset):
            raise ValueError("发布 asset_path 必须是有效的相对文件路径。")
        asset_url = base + "/" + "/".join(quote(part, safe="-._~") for part in asset.parts)
        if update["download_url"] != asset_url or update.get("file_name") != asset.name:
            raise ValueError("发布下载地址、文件名与后端 asset_path/download_base 不一致。")
        if name == "music-windows":
            https_url(update["feed_url"])
            feed = update.get("feed_path")
            if feed != str(asset.parent) or update["feed_url"].rstrip("/") != base + "/" + "/".join(quote(part, safe="-._~") for part in asset.parent.parts):
                raise ValueError("Windows feed_path 必须指向本版本安装包和 latest.yml 所在目录，不能只填写 feed_url。")
        old = records[name]
        if update["version"] == old["version"] and old.get("sha256", "").lower() != update["sha256"]:
            raise ValueError(f"{name} 同版本存在不同的哈希。请提升版本。")
        if all(old.get(key) == value for key, value in update.items() if key != "published_at"):
            continue
        old.update(update)
    return before, {key: records[key] for key in updates}


def validate_source_ids(sources):
    ids, api_ids = set(), set()
    for source in sources:
        source_id = safe_name(source["source_id"])
        api_id = "primary" if source["order"] == 1 else "source_" + re.sub(r"[^A-Za-z0-9_-]", "_", source_id).lower()
        if source_id.lower() in ids or api_id in api_ids:
            raise ValueError(f"订阅源 ID 重复 {source_id}。")
        ids.add(source_id.lower())
        api_ids.add(api_id)


def account_source_entries(job, document, prepared=None):
    sources = entries(document, job["entriesKey"])
    root = Path(job["path"]).parent.resolve()
    if (not isinstance(sources, dict) or not sources or not Path(job["contentRoot"]).is_absolute()
            or Path(job["contentRoot"]).resolve() != root or job["fileField"] != "file"):
        raise ValueError("账号订阅源使用 sources 对象和 file 字段，脚本根目录应配置为清单所在目录。")
    default = document.get("default_source_id")
    users = document.get("users", {})
    if (not isinstance(default, str) or default not in sources or not isinstance(users, dict)
            or any(not isinstance(value, str) or value not in sources for value in users.values())):
        raise ValueError("默认源或账号分配引用了不存在的订阅源。")
    records = []
    active = document.get("default_source_ids", [default])
    if (not isinstance(active, list) or not active or not all(isinstance(value, str) for value in active)
            or active[0] != default or len(set(active)) != len(active) or any(value not in sources for value in active)):
        raise ValueError("多源启用清单无效。")
    prepared = prepared or {}
    for source_id in [*active, *(key for key in sources if key not in active)]:
        entry = sources[source_id]
        if not isinstance(entry, dict):
            raise ValueError(f"订阅源条目格式无效 {source_id}。")
        if entry.get("source_mode") == "link":
            records.append({**entry, "source_id": source_id, "order": len(records) + 1,
                            "is_default": source_id == default, "enabled": source_id in active,
                            "assigned_users": sum(value == source_id for value in users.values())})
            continue
        name, version = entry.get("name"), entry.get("version")
        revision, relative = entry.get("revision", 0), entry.get("file")
        if (not isinstance(name, str) or not 1 <= len(name) <= 64
                or not isinstance(version, str) or not 1 <= len(version) <= 64
                or type(revision) is not int or revision < 0
                or not isinstance(relative, str) or not 1 <= len(relative) <= 512):
            raise ValueError(f"账号订阅源的名称、版本、修订号或文件字段无效 {source_id}。")
        path = PurePosixPath(relative.strip().replace("\\", "/"))
        if path.is_absolute() or ".." in path.parts:
            raise ValueError(f"订阅源脚本路径必须在清单目录内 {source_id}。")
        target = child_path(root, str(path))
        content = prepared.get(target)
        if content is None:
            content = target.read_bytes()
        checksum = entry.get("sha256", "")
        if (not isinstance(checksum, str) or not re.fullmatch(r"[0-9a-fA-F]{64}", checksum)
                or not content or len(content) > 2 * 1024 * 1024 or digest(content) != checksum.lower()):
            raise ValueError(f"当前服务器脚本与清单不匹配 {source_id}。")
        records.append({
            **entry, "source_id": source_id, "order": len(records) + 1,
            "revision": revision or int(target.stat().st_mtime * 1000),
            "max_size": 2 * 1024 * 1024, "schema_version": 1,
            "is_default": source_id == default,
            "enabled": source_id in active,
            "assigned_users": sum(value == source_id for value in users.values()),
        })
    validate_source_ids(records)
    return root, records


def plan_account_sources(job, document):
    root, _ = account_source_entries(job, document)
    sources = entries(document, job["entriesKey"])
    changes = job["changes"]
    if not isinstance(changes, dict) or not changes:
        raise ValueError("至少选择一项订阅源操作。")
    before = encode(document)
    staged = []
    removals = {}
    selected_default = None
    had_active_list = "default_source_ids" in document
    active = list(document.get("default_source_ids", [document["default_source_id"]]))
    for source_id, change in changes.items():
        safe_name(source_id)
        operation = change.get("operation", "update")
        if operation not in ("add", "update", "remove", "set_default"):
            raise ValueError(f"未知订阅源操作 {source_id}。")
        if (operation == "add") == (source_id in sources):
            raise ValueError(f"订阅源操作与已有 ID 不符 {source_id}。")
        if operation == "remove":
            removals[source_id] = change.get("replacement_id")
            continue
        if operation == "set_default":
            if selected_default is not None:
                raise ValueError("每批只能选择一个默认订阅源。")
            selected_default = source_id
            continue
        if type(change.get("make_default", False)) is not bool:
            raise ValueError("make_default 需要为布尔值。")
        if change.get("make_default"):
            if selected_default is not None:
                raise ValueError("每批只能选择一个默认订阅源。")
            selected_default = source_id
        entry = copy.deepcopy(sources[source_id]) if operation == "update" else {}
        if entry.get("source_mode") == "link":
            raise ValueError("网址来源请在 Web 管理页修改链接，04 不下载或替换直连内容。")
        name, version = change.get("name", entry.get("name")), change["version"]
        if (not isinstance(name, str) or not 1 <= len(name.strip()) <= 64
                or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._+-]{0,63}", version)):
            raise ValueError(f"账号订阅源名称需为 1 到 64 字，版本格式需有效 {source_id}。")
        content = base64.b64decode(change["data"], validate=True)
        checksum = digest(content)
        if (not content or len(content) > 2 * 1024 * 1024 or checksum != change["sha256"]
                or not re.match(r"/\*[\s\S]+?\*/", content.decode("utf-8-sig"))):
            raise ValueError(f"订阅脚本头、大小或哈希不正确 {source_id}。")
        if entry.get("management", {}).get("edited"):
            state = entry["management"]
            if checksum != state.get("upstream_hash"):
                relative = f"pending/{source_id}/{checksum}.js"
                staged.append((child_path(root, relative), content))
                state.update(upstream_hash=checksum, last_result="pending",
                             pending={"file": relative, "sha256": checksum, "created_at": datetime.now(timezone.utc).isoformat()})
                sources[source_id] = entry
            continue
        provenance_changed = any(change.get(key, entry.get(key)) != entry.get(key)
                                 for key in ("origin_kind", "origin_filename", "origin_url"))
        if (operation == "update" and entry["sha256"].lower() == checksum
                and entry["version"] == version and entry["name"] == name and not provenance_changed):
            continue
        revision = entry.get("revision", 0) + 1
        relative = f"versions/{source_id}/{revision}-{checksum}.js"
        target = child_path(root, relative)
        entry.update(name=name, version=version, revision=revision, file=relative,
                     sha256=checksum, updated_at=datetime.now(timezone.utc).isoformat())
        sources[source_id] = entry
        if change.get("origin_kind") in ("file", "url"):
            entry["origin_kind"] = change["origin_kind"]
            entry["origin_filename"] = change.get("origin_filename", "source.js")
            if change["origin_kind"] == "url":
                entry["origin_url"] = https_url(change["origin_url"])
            else:
                entry.pop("origin_url", None)
        if operation == "add":
            active.append(source_id)
        staged.append((target, content))
    survivors = set(sources) - set(removals)
    if not survivors:
        raise ValueError("发布后至少保留一个订阅源。")
    if selected_default is not None:
        if selected_default not in survivors:
            raise ValueError("新默认源必须保留在本次清单中。")
        document["default_source_id"] = selected_default
    for source_id, replacement in removals.items():
        referenced = (document["default_source_id"] == source_id
                      or source_id in document.get("users", {}).values())
        if referenced and replacement not in survivors:
            raise ValueError(f"删除默认源或已分配的源时，需要指定保留的替代源 replacement_id {source_id}。")
        if replacement is not None and replacement not in survivors:
            raise ValueError(f"替代源不存在或也被删除 {source_id}。")
        if document["default_source_id"] == source_id:
            document["default_source_id"] = replacement
        for user_id, assigned in document.get("users", {}).items():
            if assigned == source_id:
                document["users"][user_id] = replacement
        del sources[source_id]
        active = [value for value in active if value != source_id]
    default = document["default_source_id"]
    if had_active_list or any(change.get("operation") == "add" for change in changes.values()):
        document["default_source_ids"] = [default, *(value for value in active if value != default)]
    _, records = account_source_entries(job, document, dict(staged))
    if len(encode(document)) > 256 * 1024:
        raise ValueError("订阅源清单超过当前后端支持的 256 KiB。")
    return staged, describe_sources(records), before != encode(document)


def source_entries(job, document):
    sources = entries(document, job["entriesKey"])
    if isinstance(sources, dict):
        return account_source_entries(job, document)
    if not isinstance(sources, list) or not sources:
        raise ValueError("订阅清单至少需要一个源。请核对配置中的 EntriesKey。")
    orders = set()
    root = Path(job["contentRoot"])
    field = job["fileField"]
    if not root.is_absolute() or not root.is_dir() or not field or field in (*SOURCE_FIELDS, "source_id", "order", "schema_version", "sources"):
        raise ValueError("请配置后端的脚本目录与路径字段。")
    root = root.resolve(strict=True)
    for source in sources:
        source_id = source["source_id"]
        order = source["order"]
        if (type(order) is not int or not 0 < order < 2**53 or order in orders
                or type(source["revision"]) is not int or source["revision"] < 0
                or type(source["max_size"]) is not int or not 0 < source["max_size"] <= 2 * 1024 * 1024):
            raise ValueError(f"源 ID、排序、大小上限或修订号无效 {source_id}。")
        https_url(source["content_url"])
        orders.add(order)
        script = child_path(root, source[field])
        if script.stat().st_size > source["max_size"] or digest(script.read_bytes()) != source["sha256"].lower():
            raise ValueError(f"当前服务器脚本与清单不匹配 {source_id}。")
    validate_source_ids(sources)
    return root, sources


def describe_sources(sources):
    return [{key: source[key] for key in (*SOURCE_FIELDS, "source_id", "order", "is_default", "enabled", "assigned_users") if key in source}
            for source in sorted(sources, key=lambda source: source["order"])]


def list_source_locations(job, document):
    sources = entries(document, job["entriesKey"])
    if isinstance(sources, dict):
        default = document.get("default_source_id")
        users = document.get("users", {})
        active = document.get("default_source_ids", [default])
        if not isinstance(active, list) or not all(isinstance(value, str) and value in sources for value in active):
            raise ValueError("多源启用清单无效。")
        ordered_ids = [*active, *(value for value in sources if value not in active)]
        sources = [{
            **sources[source_id], "source_id": source_id, "order": index + 1,
            "is_default": source_id == default,
            "is_enabled": source_id in active,
            "assigned_users": sum(value == source_id for value in users.values()) if isinstance(users, dict) else 0,
        } for index, source_id in enumerate(ordered_ids)]
    if not isinstance(sources, list):
        raise ValueError("订阅清单格式不正确，请核对 Sources.EntriesKey。")
    locations = []
    field = job.get("fileField")
    for source in sorted(sources, key=lambda item: item["order"]):
        entry = {key: source[key] for key in ("source_id", "name", "version", "order", "is_default", "is_enabled", "assigned_users") if key in source}
        filename = source.get(field) if field else None
        if isinstance(filename, str) and filename:
            entry["file_name"] = filename.replace("\\", "/").rsplit("/", 1)[-1]
        if source.get("origin_filename"):
            entry["file_name"] = source["origin_filename"]
        url = urlsplit(source.get("origin_url") or source.get("content_url", ""))
        if url.scheme == "https" and url.hostname and not url.username and not url.password:
            entry["download_url"] = urlunsplit((url.scheme, url.netloc, url.path, "", ""))
        locations.append(entry)
    return locations


def source_url(template, source_id, revision, relative):
    url = template.replace("{source_id}", source_id).replace("{revision}", str(revision)).replace("{file}", relative)
    if "{" in url or "}" in url:
        raise ValueError("订阅源地址模板包含未知占位符。")
    return https_url(url)


def plan_sources(job, document):
    if isinstance(entries(document, job["entriesKey"]), dict):
        return plan_account_sources(job, document)
    root, sources = source_entries(job, document)
    changes = job["changes"]
    by_id = {entry["source_id"]: entry for entry in sources}
    if not isinstance(changes, dict) or not changes:
        raise ValueError("至少选择一项订阅源操作。")
    for source_id, change in changes.items():
        safe_name(source_id)
        operation = change.get("operation", "update")
        if operation not in ("add", "update", "remove"):
            raise ValueError(f"未知订阅源操作 {source_id}。")
        if operation == "add" and source_id in by_id:
            raise ValueError(f"订阅源 ID 已存在 {source_id}。")
        if operation != "add" and source_id not in by_id:
            raise ValueError(f"找不到要操作的订阅源 {source_id}。")
    count = len(sources) + sum(change.get("operation") == "add" for change in changes.values())
    count -= sum(change.get("operation") == "remove" for change in changes.values())
    if count < 1:
        raise ValueError("发布后至少保留一个订阅源，供现有清单的主源字段使用。")
    if count != LEGACY_SOURCE_COUNT and job.get("allowVariableCount") is not True:
        raise ValueError("旧版客户端要求恰好 5 个源。客户端更新后可开启 Sources.AllowVariableCount。")
    field = job["fileField"]
    template = job["urlTemplate"]
    sample = sources[0]
    next_order = max(entry["order"] for entry in sources) + 1
    updated_at = datetime.now(timezone.utc).isoformat()
    staged = []
    modified = False
    for source_id, change in changes.items():
        operation = change.get("operation", "update")
        if operation == "remove":
            sources.remove(by_id.pop(source_id))
            modified = True
            continue
        if operation == "add":
            if not template or not any(placeholder in template for placeholder in ("{source_id}", "{file}")):
                raise ValueError("添加订阅源需要配置包含 {source_id} 或 {file} 的 Sources.ContentUrlTemplate。")
            if next_order >= 2**53:
                raise ValueError("订阅源排序超出客户端可读取的范围。")
            entry = {"source_id": source_id, "schema_version": 1, "order": next_order, "max_size": sample["max_size"]}
        else:
            entry = by_id[source_id]
        version = change["version"]
        name = change.get("name", entry.get("name"))
        if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._+-]{0,63}", version):
            raise ValueError(f"订阅源版本无效 {source_id}。")
        if (operation == "add" or "name" in change) and (not isinstance(name, str) or not name.strip() or len(name) > 100):
            raise ValueError(f"订阅源显示名称无效 {source_id}。")
        file_bytes = base64.b64decode(change["data"], validate=True)
        sha256 = digest(file_bytes)
        if not file_bytes or len(file_bytes) > entry["max_size"] or sha256 != change["sha256"]:
            raise ValueError(f"新脚本超过大小上限或上传哈希不符 {source_id}。")
        if not re.match(r"/\*[\s\S]+?\*/", file_bytes.decode("utf-8")):
            raise ValueError(f"缺少客户端支持的脚本头 {source_id}。")
        if operation == "update" and sha256 == entry["sha256"].lower() and version == entry["version"] and name == entry.get("name"):
            continue
        revision = entry.get("revision", 0) + 1
        relative = f"versions/{source_id}/{revision}-{sha256}.js"
        target = child_path(root, relative)
        entry[field] = str(target) if Path(entry.get(field, sample[field])).is_absolute() else relative
        url = source_url(template, source_id, revision, relative) if template else entry["content_url"]
        entry.update(version=version, revision=revision, sha256=sha256, content_url=url, updated_at=updated_at)
        if name is not None:
            entry["name"] = name
        if operation == "add":
            by_id[source_id] = entry
            sources.append(entry)
            next_order += 1
        staged.append((target, file_bytes))
        modified = True
    validate_source_ids(sources)
    for source_id in changes:
        if source_id in by_id and sum(entry["content_url"] == by_id[source_id]["content_url"] for entry in sources) != 1:
            raise ValueError(f"订阅地址与其他源重复 {source_id}。")
    if modified and isinstance(document, dict) and "source_id" in document:
        primary = by_id.get(document["source_id"]) or min(sources, key=lambda source: source["order"])
        for key in ("source_id", "order", *SOURCE_FIELDS, field):
            if key in document and key in primary:
                document[key] = primary[key]
    return staged, describe_sources(sources), modified


def transaction_dir(path, kind, run, backup_root=None):
    root = Path(backup_root) if backup_root else path.parent / "backups"
    if not root.is_absolute():
        raise ValueError("事务备份目录需要填写绝对路径。")
    return root / f"music-{kind}-{safe_name(run)}"


def activate(job, kind, path, raw, document):
    if digest(raw) != job["expected"]:
        raise ValueError("清单在预检后发生改变，请重新运行。")
    staged = []
    if kind == "release":
        before, after = plan_releases(job, document)
        result = {}
        changed = before != after
    else:
        staged, expected_sources, changed = plan_sources(job, document)
        result = {"sources": expected_sources}
    if not changed:
        return {"changed": False, **result}
    backup = transaction_dir(path, kind, job["run"], job.get("backupRoot"))
    backup.mkdir(mode=0o750, parents=True, exist_ok=False)
    mode = stat.S_IMODE(path.stat().st_mode)
    new_bytes = encode(document)
    atomic_write(backup / "previous.json", raw, 0o600)
    receipt = {"expectedAfter": digest(new_bytes), "manifest": str(path)}
    if kind == "release":
        receipt.update(before=before, after=after, entriesKey=job["entriesKey"])
    atomic_write(backup / "transaction.json", encode(receipt), 0o600)
    for target, content in staged:
        target.parent.mkdir(mode=0o755, parents=True, exist_ok=True)
        if target.exists():
            if digest(target.read_bytes()) != digest(content):
                raise ValueError("版本化音源文件内容冲突。")
        else:
            atomic_write(target, content, 0o644)
    atomic_write(path, new_bytes, mode)
    return {"changed": True, "backup": str(backup), **result}


def rollback(job, kind, path, raw, document):
    backup = transaction_dir(path, kind, job["run"], job.get("backupRoot"))
    receipt_path = backup / "transaction.json"
    if not receipt_path.is_file():
        return {"restored": False}
    receipt = decode(receipt_path.read_bytes())
    if receipt["manifest"] != str(path):
        raise ValueError("备份与当前清单路径不匹配。")
    previous = (backup / "previous.json").read_bytes()
    if previous == raw:
        return {"restored": False, "backup": str(backup)}
    mode = stat.S_IMODE(path.stat().st_mode)
    if digest(raw) == receipt["expectedAfter"]:
        atomic_write(path, previous, mode)
    elif kind == "release":
        records = release_records(document, receipt["entriesKey"], set(receipt["after"]))
        if any(records[key] != value for key, value in receipt["after"].items()):
            raise ValueError(f"有其他操作更新了本次条目，请根据备份检查 {backup}。")
        records.update(receipt["before"])
        atomic_write(path, encode(document), mode)
    else:
        raise ValueError(f"订阅清单已经变化，请根据备份检查 {backup}。")
    return {"restored": True, "backup": str(backup)}


def run(job):
    kind = job["kind"]
    operation = job["operation"]
    if kind not in ("release", "sources"):
        raise ValueError("未知清单类型。")
    path = manifest_path(job["path"])
    if operation in ("read", "plan", "list", "verify"):
        raw = path.read_bytes()
        document = decode(raw)
        if kind == "release":
            if operation in ("list", "verify"):
                raise ValueError("发布清单不支持订阅源查看或账号验收操作。")
            names = set(job["clients"])
            records = release_records(document, job["entriesKey"], names)
            if job.get("updates"):
                # 读取阶段就验证本次元数据；不修改线上文件，避免上传后才暴露字段契约错误。
                plan_releases(job, copy.deepcopy(document))
            return {"expected": digest(raw), "records": {key: records[key] for key in names}}
        account = isinstance(entries(document, job["entriesKey"]), dict)
        source_format = {"format": "account" if account else "bundle"}
        if operation == "list":
            return {"expected": digest(raw), "sources": list_source_locations(job, document), **source_format}
        if operation == "plan":
            if digest(raw) != job["expected"]:
                raise ValueError("清单在预检后发生改变，请重新运行。")
            _, sources, changed = plan_sources(job, document)
            return {"sources": sources, "changed": changed, **source_format}
        if operation == "verify":
            if not account or type(job.get("verificationUserId")) is not int or job["verificationUserId"] < 1:
                raise ValueError("账号订阅验收需要有效的账号编号和账号格式清单。")
            _, sources = source_entries(job, document)
            assigned = document.get("users", {}).get(str(job["verificationUserId"]))
            ids = [assigned] if assigned else document.get("default_source_ids", [document["default_source_id"]])
            by_id = {entry["source_id"]: entry for entry in sources}
            selected = [{**by_id[source_id], "order": index} for index, source_id in enumerate(ids, 1)]
            return {"expected": digest(raw), "sources": describe_sources(selected), **source_format}
        _, sources = source_entries(job, document)
        return {"expected": digest(raw), "sources": describe_sources(sources), **source_format}
    if operation not in ("activate", "rollback"):
        raise ValueError("未知清单操作。")
    with (path.parent / f".{path.name}.music.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        raw = path.read_bytes()
        document = decode(raw)
        return activate(job, kind, path, raw, document) if operation == "activate" else rollback(job, kind, path, raw, document)


if __name__ == "__main__":
    try:
        print(json.dumps({"ok": True, "result": run(json.load(sys.stdin))}, ensure_ascii=False))
    except PermissionError:
        print(json.dumps({"ok": False, "error": "当前 SSH 登录用户没有读取或修改服务器清单、脚本目录或备份目录的权限。", "error_code": "file_permission"}, ensure_ascii=False))
    except FileNotFoundError:
        print(json.dumps({"ok": False, "error": "服务器上找不到清单或引用的文件，请核对配置路径。", "error_code": "file_missing"}, ensure_ascii=False))
    except OSError:
        print(json.dumps({"ok": False, "error": "服务器文件操作未完成，请检查目录权限、磁盘空间和文件系统状态。", "error_code": "filesystem"}, ensure_ascii=False))
    except (ValueError, KeyError, TypeError) as error:
        print(json.dumps({"ok": False, "error": str(error)}, ensure_ascii=False))
