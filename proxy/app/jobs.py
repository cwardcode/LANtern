import asyncio
import hashlib
import json
import re
import shutil
import threading
import uuid
import zipfile
from dataclasses import dataclass, field
from pathlib import Path
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit

import httpx

from . import config, slicer, threemf
from .providers import all_providers


@dataclass
class Job:
    id: str
    state: str = "queued"  # queued, downloading, slicing, done, failed
    error: str | None = None
    title: str = "model"
    filaments: list[str] = field(default_factory=list)
    result: Path | None = None
    plate: int = 1
    summary: dict = field(default_factory=dict)
    filament_info: list[dict] = field(default_factory=list)
    cached: bool = False
    provenance: dict = field(default_factory=dict)

    @property
    def dir(self) -> Path:
        return config.DATA_DIR / "jobs" / self.id


JOBS: dict[str, Job] = {}
_SLICER_SLOTS = threading.BoundedSemaphore(max(1, config.SLICER_CONCURRENCY))


SLICE_VERSION = 5  # bump when slicing changes, so older cached results are not reused

MODEL_SUFFIXES = (".stl", ".3mf", ".step", ".stp")


def _safe(name: str) -> str:
    clean = re.sub(r"[^A-Za-z0-9._-]+", "_", name)
    if len(clean) > 80:  # keep the extension, OrcaSlicer picks the format from it
        suffix = ".gcode.3mf" if clean.lower().endswith(".gcode.3mf") else Path(clean).suffix[:12]
        clean = clean[: 80 - len(suffix)] + suffix
    return clean or "model"


def _prune(folder: Path, limit: int, count: int | None = None) -> None:
    if not folder.exists(): return
    files = [p for p in folder.iterdir() if p.is_dir() or p.is_file()]
    files.sort(key=lambda p: p.stat().st_mtime, reverse=True)
    total = 0
    for i, p in enumerate(files):
        size = sum(f.stat().st_size for f in p.rglob("*") if f.is_file()) if p.is_dir() else p.stat().st_size
        total += size
        if total > limit or count is not None and i >= count:
            if p.is_dir(): shutil.rmtree(p)
            else: p.unlink()


def persist(job: Job) -> None:
    job.dir.mkdir(parents=True, exist_ok=True)
    data = {"id": job.id, "state": job.state, "error": job.error, "title": job.title, "filaments": job.filaments,
            "plate": job.plate, "summary": job.summary, "filament_info": job.filament_info, "cached": job.cached,
            "provenance": job.provenance}
    target = job.dir / "manifest.json"
    tmp = job.dir / "manifest.tmp"
    tmp.write_text(json.dumps(data))
    tmp.replace(target)


def restore(job_id: str) -> Job | None:
    if not re.fullmatch(r"[a-f0-9]{12}", job_id): return None
    folder = config.DATA_DIR / "jobs" / job_id
    manifest = folder / "manifest.json"
    if manifest.is_file():
        try:
            data = json.loads(manifest.read_text())
            if data.get("id") != job_id: return None
            result = folder / "result.gcode.3mf"
            job = Job(**data)
            if job.state in {"queued", "downloading", "slicing"}:
                job.state = "failed"; job.error = "Proxy restarted before this job finished; submit it again."
            if job.state == "done" and result.is_file(): job.result = result
            elif job.state == "done": job.state = "failed"; job.error = "The sliced result is no longer available."
            return job
        except (ValueError, TypeError, KeyError):
            return None
    result = folder / "result.gcode.3mf"
    if result.is_file(): return Job(id=job_id, state="done", result=result)
    return None


def zip_models(z: zipfile.ZipFile) -> list[str]:
    """Printable files inside a marketplace ZIP, ignoring macOS metadata."""
    if sum(i.file_size for i in z.infolist()) > config.MAX_ZIP_BYTES:
        raise ValueError("ZIP expansion exceeds the proxy limit")
    return [
        i.filename for i in z.infolist()
        if not i.is_dir() and i.filename.lower().endswith(MODEL_SUFFIXES)
        and not i.filename.startswith("__MACOSX/") and not Path(i.filename).name.startswith(".")
    ]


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


def _is_sliced(path: Path) -> bool:
    if not zipfile.is_zipfile(path):
        return False
    with zipfile.ZipFile(path) as z:
        return any(n.endswith(".gcode") for n in z.namelist())


def cache_key(src: Path, machine: str, process: str, filaments: list[str], overrides: dict,
              plate: int = 1, arrange: bool = False, colors: list[str] | None = None, custom_filament: dict | None = None) -> str:
    h = hashlib.sha256()
    with src.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    h.update(json.dumps([SLICE_VERSION, machine, process, filaments, overrides, plate, arrange, colors, custom_filament], sort_keys=True).encode())
    return h.hexdigest()


async def run(job: Job, provider: str | None, model_id: str, file_id: str, file_name: str,
              machine: str, process: str, filaments: list[str], overrides: dict | None = None,
              src: Path | None = None, plate: int = 1, arrange: bool = False, colors: list[str] | None = None, custom_filament: dict | None = None):
    """Fetch the model (unless `src` is already on disk), slice it, and record the result."""
    overrides = overrides or {}
    try:
        job.dir.mkdir(parents=True, exist_ok=True)
        job.provenance = {"machine": machine, "process": process, "filaments": filaments, "overrides": overrides,
                          "plate": plate, "arrange": arrange, "colors": colors or [],
                          "custom_filament": custom_filament.get("name") if custom_filament else None}
        persist(job)
        if src is None:
            job.state = "downloading"
            persist(job)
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
            job.provenance["source"] = "pre-sliced; requested profiles were not applied"
            job.result = job.dir / "result.gcode.3mf"
            shutil.copy(src, job.result)
        else:
            job.provenance["source"] = "OrcaSlicer"
            cached = config.DATA_DIR / "cache" / f"{cache_key(src, machine, process, filaments, overrides, plate, arrange, colors, custom_filament)}.gcode.3mf"
            job.result = job.dir / "result.gcode.3mf"
            if cached.exists():
                shutil.copy(cached, job.result)
                job.cached = True
            else:
                job.state = "slicing"
                persist(job)
                await asyncio.to_thread(_SLICER_SLOTS.acquire)
                try:
                    if custom_filament:
                        job.result = await slicer.slice_model(src, job.dir, machine, process, filaments, overrides,
                                                              plate, arrange, colors, custom_filament)
                    elif colors:
                        job.result = await slicer.slice_model(src, job.dir, machine, process, filaments, overrides,
                                                              plate, arrange, colors)
                    else:
                        job.result = await slicer.slice_model(src, job.dir, machine, process, filaments, overrides, plate, arrange)
                finally:
                    _SLICER_SLOTS.release()
                cached.parent.mkdir(parents=True, exist_ok=True)
                temp = cached.with_suffix(".tmp")
                shutil.copy(job.result, temp); temp.replace(cached)
        sliced = threemf.gcode_plates(job.result)
        job.plate = plate if plate in sliced or not sliced else sliced[0]
        job.filament_info = threemf.filament_info(job.result, job.plate)
        job.summary = threemf.summary(job.result, job.plate)
        job.summary.update(threemf.machine_settings(job.result, job.plate))
        job.state = "done"
        persist(job)
        _prune(config.DATA_DIR / "cache", config.MAX_CACHE_BYTES)
    except httpx.HTTPError:
        job.state = "failed"
        job.error = "Marketplace download failed; check the provider and its credentials."
    except Exception as e:  # surfaced to the client via /jobs/{id}
        job.state = "failed"
        job.error = str(e)
        for secret in (config.THINGIVERSE_TOKEN, config.MMF_KEY, config.CULTS_KEY):
            if secret:
                job.error = job.error.replace(secret, "[redacted]")
    finally:
        persist(job)
        _prune(config.DATA_DIR / "jobs", config.MAX_CACHE_BYTES, config.MAX_JOB_COUNT)


def create(title: str, filaments: list[str]) -> Job:
    job = Job(id=uuid.uuid4().hex[:12], title=title, filaments=filaments)
    JOBS[job.id] = job
    persist(job)
    return job


def start(job: Job, *args, **kwargs):
    task = asyncio.create_task(run(job, *args, **kwargs))
    task.add_done_callback(lambda t: JOBS.pop(job.id, None) if t.done() else None)
