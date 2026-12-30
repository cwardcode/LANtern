import asyncio
import hashlib
import json
import re
import shutil
import uuid
import zipfile
from dataclasses import dataclass, field
from pathlib import Path
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit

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
    cached: bool = False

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


def cache_key(src: Path, machine: str, process: str, filaments: list[str], overrides: dict) -> str:
    h = hashlib.sha256()
    with src.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    h.update(json.dumps([machine, process, filaments, overrides], sort_keys=True).encode())
    return h.hexdigest()


async def run(job: Job, provider: str | None, model_id: str, file_id: str, file_name: str,
              machine: str, process: str, filaments: list[str], overrides: dict | None = None,
              src: Path | None = None):
    """Fetch the model (unless `src` is already on disk), slice it, and record the result."""
    overrides = overrides or {}
    try:
        job.dir.mkdir(parents=True, exist_ok=True)
        if src is None:
            job.state = "downloading"
            prov = all_providers()[provider]
            url = await prov.download_url(model_id, file_id)
            parsed = urlsplit(url)
            if parsed.scheme != "https" or not parsed.hostname:
                raise RuntimeError("Marketplace returned an invalid download URL")
            headers = ({"Authorization": f"Bearer {config.THINGIVERSE_TOKEN}"}
                       if provider == "thingiverse" and parsed.hostname == "api.thingiverse.com" else None)
            if provider == "myminifactory" and parsed.hostname in {"www.myminifactory.com", "myminifactory.com"}:
                params = [(k, v) for k, v in parse_qsl(parsed.query, keep_blank_values=True) if k != "key"]
                params.append(("key", config.MMF_KEY))
                url = urlunsplit(parsed._replace(query=urlencode(params)))
            src = job.dir / _safe(file_name)
            await _download(url, src, headers)

        if file_name.lower().endswith(".gcode.3mf") or _is_sliced(src):
            job.result = job.dir / "result.gcode.3mf"
            shutil.copy(src, job.result)
        else:
            cached = config.DATA_DIR / "cache" / f"{cache_key(src, machine, process, filaments, overrides)}.gcode.3mf"
            job.result = job.dir / "result.gcode.3mf"
            if cached.exists():
                shutil.copy(cached, job.result)
                job.cached = True
            else:
                job.state = "slicing"
                job.result = await slicer.slice_model(src, job.dir, machine, process, filaments, overrides)
                cached.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy(job.result, cached)
        job.filament_info = filament_info(job.result)
        job.state = "done"
    except httpx.HTTPError:
        job.state = "failed"
        job.error = "Marketplace download failed; check the provider and its credentials."
    except Exception as e:  # surfaced to the client via /jobs/{id}
        job.state = "failed"
        job.error = str(e)
        for secret in (config.THINGIVERSE_TOKEN, config.MMF_KEY, config.CULTS_KEY):
            if secret:
                job.error = job.error.replace(secret, "[redacted]")


def create(title: str, filaments: list[str]) -> Job:
    job = Job(id=uuid.uuid4().hex[:12], title=title, filaments=filaments)
    JOBS[job.id] = job
    return job


def start(job: Job, *args, **kwargs):
    asyncio.create_task(run(job, *args, **kwargs))
