"""Server-side, allowlisted backups; never archive credentials or printer pins."""
import hashlib
import json
import re
import shutil
import tarfile
import tempfile
import time
from pathlib import Path

from . import config

_LIMIT = 500 * 1024 * 1024
_JOB = re.compile(r"jobs/[a-f0-9]{12}/(?:manifest\.json|result\.gcode\.3mf)")
_JOURNAL = re.compile(r"journal/[A-Za-z0-9_-]{1,64}/[a-f0-9]{24}/[0-9]{1,20}/(?:Start|First_layer|Finished|Failed)\.jpg")


def _root() -> Path:
    return config.DATA_DIR / "backups"


def _allowed(name: str) -> bool:
    return name == "admin-events.json" or bool(_JOB.fullmatch(name) or _JOURNAL.fullmatch(name))


def _hash(path: Path) -> str:
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def _files() -> list[Path]:
    found = []
    for folder in ("jobs", "journal"):
        root = config.DATA_DIR / folder
        if root.exists():
            found.extend(p for p in root.rglob("*") if p.is_file() and not p.is_symlink() and _allowed(p.relative_to(config.DATA_DIR).as_posix()))
    events = config.DATA_DIR / "admin-events.json"
    if events.is_file() and not events.is_symlink(): found.append(events)
    return sorted(found)


def _status(data: dict | None = None) -> dict:
    path = _root() / "status.json"
    if data is not None:
        tmp = path.with_suffix(".tmp"); tmp.write_text(json.dumps(data)); tmp.chmod(0o600); tmp.replace(path)
    try: return json.loads(path.read_text())
    except (OSError, ValueError): return {}


def _members(archive: Path) -> tuple[dict, list[dict]]:
    if _hash(archive) != _status().get("sha256"): raise ValueError("Backup checksum does not match; it may be damaged.")
    with tarfile.open(archive, "r:gz") as tar:
        members = tar.getmembers()
        if len(members) > 10000: raise ValueError("Backup has too many entries.")
        manifest = next((m for m in members if m.name == "backup-manifest.json"), None)
        if not manifest or not manifest.isfile() or manifest.size > 1024 * 1024: raise ValueError("Backup manifest is missing or invalid.")
        with tar.extractfile(manifest) as stream: data = json.load(stream)
        if data.get("version") != 1 or not isinstance(data.get("files"), list): raise ValueError("Unsupported backup manifest.")
        items = data["files"]
        if len(items) != len(members) - 1: raise ValueError("Backup file list does not match the archive.")
        seen = set()
        for member in members:
            if member.name == "backup-manifest.json": continue
            if not member.isfile() or not _allowed(member.name) or member.name in seen: raise ValueError("Unsafe or duplicate backup entry.")
            seen.add(member.name)
        if set(seen) != {i.get("name") for i in items if isinstance(i, dict)}: raise ValueError("Backup file list does not match the archive.")
        for item in items:
            if not isinstance(item, dict) or not isinstance(item.get("sha256"), str) or not isinstance(item.get("size"), int): raise ValueError("Invalid backup entry.")
            member = tar.getmember(item["name"])
            if member.size != item["size"] or member.size > _LIMIT: raise ValueError("Backup entry size does not match.")
            with tar.extractfile(member) as stream:
                if hashlib.file_digest(stream, "sha256").hexdigest() != item["sha256"]: raise ValueError("Backup entry checksum does not match.")
        return data, items


def status() -> dict:
    state = _status()
    archive = _root() / "lantern-backup.tar.gz"
    result = {"last_success": state.get("last_success"), "last_failure": state.get("last_failure"),
              "error": state.get("error"), "exists": archive.is_file(), "integrity": False, "files": state.get("files", 0)}
    if archive.is_file():
        try: result["integrity"] = _hash(archive) == state.get("sha256")
        except OSError as e: result["error"] = str(e)
    return result


def preview() -> dict:
    archive = _root() / "lantern-backup.tar.gz"
    if not archive.is_file(): raise ValueError("No server backup exists.")
    data, items = _members(archive)
    return {"created": data.get("created"), "files": items, "excluded": ["admin.env", "printer_pins.json", "apns.p8", "push_tokens.json", "push_status.json"]}


def create() -> dict:
    root = _root(); root.mkdir(parents=True, exist_ok=True)
    try:
        files = _files()
        if len(files) > 9999 or sum(p.stat().st_size for p in files) > _LIMIT: raise ValueError("Backup exceeds the 500 MiB or 9,999-file limit.")
        items = [{"name": p.relative_to(config.DATA_DIR).as_posix(), "size": p.stat().st_size, "sha256": _hash(p)} for p in files]
        with tempfile.NamedTemporaryFile(dir=root, suffix=".tar.gz", delete=False) as temp: target = Path(temp.name)
        try:
            with tarfile.open(target, "w:gz") as tar:
                import io
                data = json.dumps({"version": 1, "created": time.time(), "files": items}).encode()
                if len(data) > 1024 * 1024: raise ValueError("Backup manifest exceeds its limit.")
                info = tarfile.TarInfo("backup-manifest.json"); info.size = len(data); tar.addfile(info, io.BytesIO(data))
                for path in files: tar.add(path, arcname=path.relative_to(config.DATA_DIR).as_posix(), recursive=False)
            target.chmod(0o600); target.replace(root / "lantern-backup.tar.gz")
            _status({"last_success": time.time(), "sha256": _hash(root / "lantern-backup.tar.gz"), "files": len(files)})
        finally: target.unlink(missing_ok=True)
        return status()
    except (OSError, ValueError, tarfile.TarError) as e:
        _status(_status() | {"last_failure": time.time(), "error": str(e)})
        raise


def restore() -> dict:
    from . import jobs
    if any(j.state in {"queued", "downloading", "slicing"} for j in jobs.JOBS.values()):
        raise ValueError("Wait for active slicing jobs before restoring.")
    archive = _root() / "lantern-backup.tar.gz"
    if not archive.is_file(): raise ValueError("No server backup exists.")
    _, items = _members(archive)
    with tarfile.open(archive, "r:gz") as tar:
        for item in items:
            name = item["name"]; path = config.DATA_DIR / name
            path.parent.mkdir(parents=True, exist_ok=True)
            with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temp:
                tmp = Path(temp.name)
                with tar.extractfile(name) as source: shutil.copyfileobj(source, temp)
            tmp.chmod(0o600); tmp.replace(path)
    return {"restored": len(items)}
