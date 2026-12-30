import asyncio
import re
import shutil
import uuid
import zipfile
from dataclasses import dataclass, field
from pathlib import Path

import httpx

from . import config, slicer
from .providers import all_providers


@dataclass
class Job:
    id: str
    state: str = "queued"  # queued, downloading, slicing, done, failed
    error: str | None = None
    title: str = "model"
    filaments: list[str] = field(default_factory=list)
    result: Path | None = None
    plate_count: int = 1
    filament_info: list[dict] = field(default_factory=list)
    filament_info: list[dict] = field(default_factory=list)

    @property
    def dir(self) -> Path:
        return config.DATA_DIR / "jobs" / self.id


JOBS: dict[str, Job] = {}


def _safe(name: str) -> str:
    return re.sub(r"[^A-Za-z0-9._-]+", "_", name)[:80] or "model"


async def _download(url: str, dest: Path, headers: dict | None = None):
    total = 0
    async with httpx.AsyncClient(timeout=60, follow_redirects=True) as c:
        async with c.stream("GET", url, headers=headers or {}) as r:
            r.raise_for_status()
            with dest.open("wb") as f:
                async for chunk in r.aiter_bytes():
                    total += len(chunk)
                    if total > config.MAX_DOWNLOAD_BYTES:
                        raise RuntimeError("Download exceeds size limit")
                    f.write(chunk)


def filament_info(path: Path) -> list[dict]:
    """Read per-filament type/color/weight from a sliced 3MF's slice_info.config."""
    try:
        with zipfile.ZipFile(path) as z:
            xml = z.read("Metadata/slice_info.config").decode(errors="replace")
    except (KeyError, zipfile.BadZipFile):
        return []
    out = []
    for m in re.finditer(r"<filament\b([^>]*)/?>", xml):
        attrs = dict(re.findall(r'(\w+)="([^"]*)"', m.group(1)))
        try:
            out.append({
                "id": int(attrs.get("id", len(out) + 1)),
                "type": attrs.get("type", ""),
                "color": attrs.get("color", "#888888").lstrip("#")[:6],
                "used_g": float(attrs.get("used_g", 0) or 0),
            })
        except ValueError:
            continue
    return out


def filament_info(path: Path) -> list[dict]:
    """Read per-filament type/color/weight from a sliced 3MF's slice_info.config."""
    try:
        with zipfile.ZipFile(path) as z:
            xml = z.read("Metadata/slice_info.config").decode(errors="replace")
    except (KeyError, zipfile.BadZipFile):
        return []
    out = []
    for m in re.finditer(r"<filament\b([^>]*)/?>", xml):
        attrs = dict(re.findall(r'(\w+)="([^"]*)"', m.group(1)))
        try:
            out.append({
                "id": int(attrs.get("id", len(out) + 1)),
                "type": attrs.get("type", ""),
                "color": attrs.get("color", "#888888").lstrip("#")[:6],
                "used_g": float(attrs.get("used_g", 0) or 0),
            })
        except ValueError:
            continue
    return out


def _is_sliced(path: Path) -> bool:
    if not zipfile.is_zipfile(path):
        return False
    with zipfile.ZipFile(path) as z:
        return any(n.endswith(".gcode") for n in z.namelist())


async def run(job: Job, provider: str, model_id: str, file_id: str, file_name: str,
              machine: str, process: str, filaments: list[str]):
    try:
        job.dir.mkdir(parents=True, exist_ok=True)
        job.state = "downloading"
        prov = all_providers()[provider]
        url = await prov.download_url(model_id, file_id)
        headers = {"Authorization": f"Bearer {config.THINGIVERSE_TOKEN}"} if provider == "thingiverse" else None
        if provider == "myminifactory":
            url += ("&" if "?" in url else "?") + f"key={config.MMF_KEY}"
        src = job.dir / _safe(file_name)
        await _download(url, src, headers)

        if file_name.lower().endswith(".gcode.3mf") or _is_sliced(src):
            job.result = job.dir / "result.gcode.3mf"
            shutil.copy(src, job.result)
        else:
            job.state = "slicing"
            job.result = await slicer.slice_model(src, job.dir, machine, process, filaments)
        job.filament_info = filament_info(job.result)
        job.filament_info = filament_info(job.result)
        job.state = "done"
    except Exception as e:  # surfaced to the client via /jobs/{id}
        job.state = "failed"
        job.error = str(e)


def create(title: str, filaments: list[str]) -> Job:
    job = Job(id=uuid.uuid4().hex[:12], title=title, filaments=filaments)
    JOBS[job.id] = job
    return job


def start(job: Job, *args):
    asyncio.create_task(run(job, *args))
