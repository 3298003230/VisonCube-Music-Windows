"""仅向当前 SSH 用户追加指定公钥；不携带私钥、不改 SSH 服务。"""
import base64
import hashlib
import json
import os
import stat
import sys
from pathlib import Path


def configure(home, uid, apply=False, *, public_key, expected_fingerprint):
    parts = public_key.strip().split()
    if len(parts) < 2 or parts[0] not in {"ssh-ed25519", "ssh-rsa", "ecdsa-sha2-nistp256", "ecdsa-sha2-nistp384", "ecdsa-sha2-nistp521"} or "\n" in public_key or "\r" in public_key:
        raise ValueError("需要单行有效 SSH 公钥，不能提供私钥或多条记录。")
    try:
        blob = base64.b64decode(parts[1], validate=True)
    except ValueError as error:
        raise ValueError("公钥编码无效，已停止。") from error
    algorithm_length = int.from_bytes(blob[:4], "big")
    algorithm_end = 4 + algorithm_length
    if len(blob) < 4 or algorithm_length < 1 or blob[4:algorithm_end] != parts[0].encode():
        raise ValueError("公钥类型与实际内容不符，已停止。")
    if parts[0] == "ssh-ed25519" and (len(blob) != algorithm_end + 36 or blob[algorithm_end:algorithm_end + 4] != b"\x00\x00\x00\x20"):
        raise ValueError("公钥长度不正确，已停止。")
    fingerprint = "SHA256:" + base64.b64encode(hashlib.sha256(blob).digest()).decode().rstrip("=")
    if fingerprint != expected_fingerprint:
        raise ValueError("公钥指纹不符，已停止。")
    home = Path(home)
    folder = home / ".ssh"
    auth = folder / "authorized_keys"
    for path in (home, folder, auth):
        if path.is_symlink():
            raise ValueError("家目录或 SSH 授权路径是符号链接，已停止；请先核对实际路径。")
        if path.exists() and path.stat().st_uid != uid:
            raise ValueError("家目录或 SSH 文件不属于当前用户，已停止；请先核对所有者。")
    if not home.is_dir() or (folder.exists() and not folder.is_dir()) or (auth.exists() and not auth.is_file()):
        raise ValueError("SSH 授权路径类型不正确，已停止。")
    if os.name == "posix" and home.stat().st_mode & 0o022:
        raise ValueError("家目录允许其他用户写入，请先由管理员核对权限；工具不会自动修改家目录。")
    present = parts[1].encode() in (auth.read_bytes().split() if auth.exists() else [])
    result = {"present": present, "added": False, "fingerprint": fingerprint, "path": str(auth)}
    if not apply:
        return result
    folder.mkdir(mode=0o700, exist_ok=True)
    folder.chmod(0o700)
    flags = os.O_RDWR | os.O_CREAT | os.O_APPEND | getattr(os, "O_NOFOLLOW", 0)
    with os.fdopen(os.open(auth, flags, 0o600), "r+b") as target:
        current = os.fstat(target.fileno())
        if not stat.S_ISREG(current.st_mode) or current.st_uid != uid:
            raise ValueError("授权文件类型或所有者不正确，已停止。")
        if os.name == "posix":
            import fcntl
            fcntl.flock(target, fcntl.LOCK_EX)
            os.fchmod(target.fileno(), 0o600)
        else:
            os.chmod(auth, 0o600)  # 临时文件回归；正式入口要求 Linux。
        target.seek(0)
        existing = target.read()
        present = parts[1].encode() in existing.split()
        result["present"] = present
        if not present:
            target.write((b"\n" if existing and not existing.endswith(b"\n") else b"") + public_key.strip().encode() + b"\n")
            target.flush()
            os.fsync(target.fileno())
            result["added"] = True
    return result


def main():
    if os.name != "posix":
        raise ValueError("公钥配置入口需要 Linux 服务器。")
    import pwd
    request = json.load(sys.stdin)
    uid = os.getuid()
    account = pwd.getpwuid(uid)
    if account.pw_name != request["user"] or Path.home().resolve() != Path(account.pw_dir).resolve():
        raise ValueError("登录用户或家目录与本次计划不符，已停止；请勿通过 sudo 切换其他用户。")
    result = configure(Path(account.pw_dir), uid, True, public_key=request["public_key"], expected_fingerprint=request["fingerprint"])
    print("[核对] 公钥指纹", result["fingerprint"])
    print("[成功] 已追加本机发布公钥。" if result["added"] else "[已存在] 公钥已授权，保留现有记录及限制。")
    print("[成功] SSH 目录权限为 700，授权文件权限为 600。")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, TypeError, OSError) as error:
        print("[失败]", str(error) if isinstance(error, ValueError) else "服务器公钥配置未完成，请核对用户、文件所有者和访问权限。")
        raise SystemExit(1)
