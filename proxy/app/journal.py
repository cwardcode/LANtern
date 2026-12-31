"""Opt-in, bounded camera journal for the always-on printer monitor."""
import hashlib
import re
from pathlib import Path

from . import config


def key(serial: str, job: str) -> str:
    return hashlib.sha256(f"{serial}:{job}".encode()).hexdigest()[:24]


def folder(serial: str, job: str) -> Path:
    safe = re.sub(r"[^A-Za-z0-9_-]", "", serial)[:64]
    if not safe: raise ValueError("Printer serial is required")
    return config.DATA_DIR / "journal" / safe / key(serial, job)


def save(serial: str, job: str, run: int, stage: str, data: bytes) -> None:
    if not job or stage not in {"Start", "First layer", "Finished", "Failed"} or not data.startswith(b"\xff\xd8"):
        return
    base = folder(serial, job)
    target = base / str(run) / f"{stage.replace(' ', '_')}.jpg"
    target.parent.mkdir(parents=True, exist_ok=True)
    if not target.exists():
        temp = target.with_suffix(".tmp")
        temp.write_bytes(data); temp.replace(target)
    for i, run_dir in enumerate(sorted((p for p in base.iterdir() if p.is_dir()), key=lambda p: int(p.name), reverse=True)):
        if i >= 10:
            for p in run_dir.iterdir(): p.unlink(missing_ok=True)
            run_dir.rmdir()
    root = config.DATA_DIR / "journal"
    files = sorted((p for p in root.rglob("*.jpg")), key=lambda p: p.stat().st_mtime, reverse=True)
    size = 0
    for p in files:
        size += p.stat().st_size
        if size > config.MAX_JOURNAL_BYTES: p.unlink()


def latest(serial: str, job: str) -> list[dict]:
    base = folder(serial, job)
    if not base.exists(): return []
    runs = sorted((p for p in base.iterdir() if p.is_dir()), key=lambda p: int(p.name), reverse=True)
    for run in runs:
        files = sorted(run.glob("*.jpg"), key=lambda p: p.stat().st_mtime)
        if files:
            return [{"id": p.name, "stage": p.stem.replace("_", " "), "date": p.stat().st_mtime} for p in files]
    return []


def image(serial: str, job: str, name: str) -> bytes | None:
    if name not in {p["id"] for p in latest(serial, job)}: return None
    base = folder(serial, job)
    runs = sorted((p for p in base.iterdir() if p.is_dir()), key=lambda p: int(p.name), reverse=True)
    for run in runs:
        file = run / name
        if file.is_file(): return file.read_bytes()
    return None
