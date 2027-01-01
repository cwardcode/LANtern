import asyncio
import base64
import contextlib
import io
import itertools
import ipaddress
import json
import logging
import os
import httpx
import re
import secrets
import shutil
import tempfile
import time
import zipfile
import xml.etree.ElementTree as ET
from pathlib import Path

from fastapi import Depends, FastAPI, File, Form, Header, HTTPException, Query, Request, Response as FastAPIResponse, UploadFile
from fastapi.responses import FileResponse, Response, StreamingResponse
from pydantic import BaseModel, Field, field_validator
from starlette.background import BackgroundTask

from . import admin, apns, config, firmware, hms, jobs, journal, mesh, monitor, printer_ftp, profiles, slicer, threemf
from .providers import all_providers
from .providers.base import ProviderUnsupported

log = logging.getLogger("lantern.api")
CAMERA_START_TIMEOUT = 20
_AUTH_FAILURES = {}

@contextlib.asynccontextmanager
async def lifespan(_app):
    from . import operations
    operations.event("service", "Proxy started")
    for p in config.printer_configs():
        monitor.Monitor(p["ip"], p["serial"], p["code"], name=p.get("name", p["serial"])).start()
    yield


app = FastAPI(title="LANtern proxy", lifespan=lifespan)
app.include_router(admin.router)


def auth(request: Request, authorization: str = Header(default=""), token: str = ""):
    # `token` query param lets AsyncImage-style viewers authenticate without custom headers.
    if not config.API_TOKEN and config.ALLOW_UNAUTHENTICATED: return
    host = request.client.host if request.client else "unknown"
    now = time.time()
    attempts = [stamp for stamp in _AUTH_FAILURES.get(host, []) if now - stamp < 60]
    if len(attempts) >= 10: raise HTTPException(429, "Too many authentication attempts")
    if not config.API_TOKEN or not (secrets.compare_digest(authorization.encode(), f"Bearer {config.API_TOKEN}".encode()) or
                                    secrets.compare_digest(token.encode(), config.API_TOKEN.encode())):
        if len(_AUTH_FAILURES) > 1000: _AUTH_FAILURES.clear()
        _AUTH_FAILURES[host] = attempts + [now]
        raise HTTPException(401, "Invalid token")
    _AUTH_FAILURES.pop(host, None)


def target(ip: str) -> str:
    if ip in config.PRINTER_TARGETS or ip in {p["ip"] for p in config.printer_configs()}: return ip
    if config.PRINTER_TARGETS: raise HTTPException(422, "Printer target is not in PRINTER_TARGETS.")
    try: addr = ipaddress.ip_address(ip)
    except ValueError: raise HTTPException(422, "Use a LAN IP address or explicitly configure PRINTER_TARGETS.")
    if not addr.is_private or addr.is_loopback or addr.is_link_local or addr.is_multicast or addr.is_unspecified:
        raise HTTPException(422, "Printer target is outside the LAN; configure PRINTER_TARGETS explicitly.")
    return ip


@app.get("/health")
def health():
    return {"ok": True, "providers": list(all_providers()), "auth": bool(config.API_TOKEN)}


@app.get("/ready")
def ready():
    checks = {serial: {"connected": watcher.connected, "fresh": watcher.received is not None and time.time() - watcher.received < 120,
                       "error": watcher.error} for serial, watcher in monitor.MONITORS.items()}
    slicer_ok = os.access(config.ORCA_BIN, os.R_OK | os.X_OK)
    profiles_ok = os.access(config.ORCA_PROFILES, os.R_OK | os.X_OK)
    return {"ok": slicer_ok and profiles_ok, "slicer": slicer_ok, "profiles": profiles_ok, "monitors": checks, "jobs": len(jobs.JOBS)}


class PushRegistration(BaseModel):
    kind: str
    token: str
    serial: str = ""


@app.post("/api/push/register", dependencies=[Depends(auth)])
def register_push(req: PushRegistration):
    try:
        apns.register(req.kind, req.token, req.serial)
    except ValueError as e:
        raise HTTPException(422, str(e)) from e
    return {"enabled": apns.enabled()}


@app.get("/api/diagnostics", dependencies=[Depends(auth)])
def diagnostics(serial: str = ""):
    connected = monitor.MONITORS[serial].connected if serial in monitor.MONITORS else any(w.connected for w in monitor.MONITORS.values()) if not serial else False
    error = monitor.MONITORS[serial].error if serial in monitor.MONITORS else ""
    return {"apns": apns.enabled(), "sandbox": config.APNS_SANDBOX,
            "start_tokens": len(apns.available_tokens("start", serial)), "update_tokens": len(apns.available_tokens("update", serial)),
            "monitor": any(p["serial"] == serial for p in config.printer_configs()) if serial else bool(config.printer_configs()),
            "monitor_connected": connected, "monitor_error": error, "push": apns.diagnostics(serial)}


@app.get("/api/printer/telemetry", dependencies=[Depends(auth)])
def telemetry(serial: str):
    watcher = monitor.MONITORS.get(serial)
    if watcher is None: raise HTTPException(404, "No proxy monitor is configured for this printer")
    if watcher.received is None: raise HTTPException(503, "The proxy has not received printer status")
    return {"state": watcher.state.get("gcode_state", ""), "job": watcher.state.get("subtask_name", ""),
            "percent": watcher.state.get("mc_percent", 0), "received": watcher.received}


@app.get("/api/camera/snapshot", dependencies=[Depends(auth)])
async def camera_snapshot(ip: str, code: str):
    target(ip)
    data = await asyncio.to_thread(monitor.snapshot, ip, code)
    if not data: raise HTTPException(502, "No camera frame received")
    return Response(data, media_type="image/jpeg", headers={"Cache-Control": "no-store"})


@app.get("/api/printer/journal", dependencies=[Depends(auth)])
def printer_journal(serial: str, job: str):
    if serial not in {p["serial"] for p in config.printer_configs()}: raise HTTPException(404, "No proxy monitor is configured for this printer")
    try: return journal.latest(serial, job)
    except ValueError as e: raise HTTPException(422, str(e)) from e


@app.get("/api/printer/journal/{name}", dependencies=[Depends(auth)])
def printer_journal_image(name: str, serial: str, job: str):
    if serial not in {p["serial"] for p in config.printer_configs()}: raise HTTPException(404, "No proxy monitor is configured for this printer")
    try: data = journal.image(serial, job, name)
    except ValueError as e: raise HTTPException(422, str(e)) from e
    if data is None: raise HTTPException(404, "No journal capture")
    return Response(data, media_type="image/jpeg", headers={"Cache-Control": "no-store"})


@app.get("/api/profiles", dependencies=[Depends(auth)])
def get_profiles():
    return {
        "machines": profiles.list_profiles("machine"),
        "processes": profiles.list_profiles("process"),
        "filaments": profiles.list_profiles("filament"),
        "defaults": {"machine": config.DEFAULT_MACHINE, "process": config.DEFAULT_PROCESS, "filament": config.DEFAULT_FILAMENT},
    }


@app.get("/api/profiles/{kind}/{name}", dependencies=[Depends(auth)])
def get_profile(kind: str, name: str):
    try: return profiles.public_profile(kind, name)
    except (ValueError, KeyError) as e: raise HTTPException(422, str(e)) from e


def _failure_reason(error: Exception) -> str:
    """Describe a provider failure without logging request URLs, which can carry API keys."""
    response = getattr(error, "response", None)
    if response is None:
        return type(error).__name__
    if response.headers.get("cf-mitigated") == "challenge":
        return f"HTTP {response.status_code}, blocked by the site's Cloudflare bot challenge"
    return f"HTTP {response.status_code}"


@app.get("/api/search", dependencies=[Depends(auth)])
async def search(response: FastAPIResponse, q: str = "", page: int = 1, sort: str = "relevant",
                 nsfw: bool = False, providers: str = ""):
    """Search or browse (empty q) across all enabled sites, interleaving results."""
    avail = all_providers()
    names = [n for n in providers.split(",") if n in avail] or list(avail)

    async def one(n):
        try:
            return await avail[n].search(q, page, sort, nsfw)
        except Exception as e:
            log.warning("Marketplace search failed for %s: %s", n, _failure_reason(e))
            admin.provider_status(n, _failure_reason(e))
            return None
        else:
            admin.provider_status(n)

    results = await asyncio.gather(*(one(n) for n in names))
    failed = [name for name, result in zip(names, results) if result is None]
    if failed:
        response.headers["X-LANtern-Failed-Providers"] = ",".join(failed)
    if not names or len(failed) == len(names):
        raise HTTPException(502, "Marketplace search failed for all enabled providers; check proxy logs and credentials")
    return [r for group in itertools.zip_longest(*(result for result in results if result is not None))
            for r in group if r]


@app.get("/api/models/{provider}/{model_id}/files", dependencies=[Depends(auth)])
async def model_files(provider: str, model_id: str):
    prov = all_providers().get(provider)
    if not prov:
        raise HTTPException(404, "Unknown provider")
    try:
        return await prov.files(model_id)
    except ProviderUnsupported as e:
        raise HTTPException(501, str(e)) from e


class JobRequest(BaseModel):
    provider: str
    model_id: str
    file_id: str
    file_name: str
    title: str = "model"
    machine: str = config.DEFAULT_MACHINE
    process: str = config.DEFAULT_PROCESS
    # One filament profile per extruder/color; the app maps them to AMS slots at print time.
    filaments: list[str] = Field(default_factory=lambda: [config.DEFAULT_FILAMENT])
    layer_height: float | None = None
    infill: int | None = Field(default=None, ge=0, le=100)
    supports: bool | None = None
    walls: int | None = Field(default=None, ge=1, le=20)
    bed_type: str | None = None
    plate: int = Field(default=1, ge=1, le=36)
    arrange: bool = False
    colors: list[str] = Field(default_factory=list)
    advanced: dict = Field(default_factory=dict)
    custom_filament: dict | None = None


@app.post("/api/jobs", dependencies=[Depends(auth)])
async def create_job(req: JobRequest):
    if req.provider not in all_providers():
        raise HTTPException(404, "Unknown provider")
    if len(req.colors) > 4 or req.colors and len(req.colors) != len(req.filaments) or any(not re.fullmatch(r"#[0-9a-fA-F]{6}", c) for c in req.colors):
        raise HTTPException(422, "Provide one #RRGGBB colour per filament (up to four).")
    req.process = profiles.machine_process(req.machine, req.process)
    if req.custom_filament:
        try: req.custom_filament = profiles.custom(req.custom_filament)
        except (ValueError, KeyError) as e: raise HTTPException(422, str(e)) from e
    req.filaments = [f if req.custom_filament and f == req.custom_filament.get("name") else profiles.machine_filament(req.machine, f) for f in req.filaments]
    job = jobs.create(req.title, req.filaments)
    overrides = slicer.process_overrides(req.layer_height, req.infill, req.supports, req.walls, req.bed_type)
    try: overrides.update(slicer.advanced_overrides(req.advanced))
    except ValueError as e: raise HTTPException(422, str(e)) from e
    jobs.start(job, req.provider, req.model_id, req.file_id, req.file_name, req.machine, req.process,
               req.filaments, overrides, plate=req.plate, arrange=req.arrange, colors=req.colors, custom_filament=req.custom_filament)
    return _view(job)


def _view(job: jobs.Job):
    return {"id": job.id, "state": job.state, "error": job.error, "title": job.title, "filaments": job.filaments, "filament_info": job.filament_info, "cached": job.cached,
            "plate": job.plate, "prediction": job.summary.get("prediction", 0), "weight": job.summary.get("weight", 0),
            "warnings": job.summary.get("warnings", []), "outside": job.summary.get("outside", False),
            "nozzle_diameter": job.summary.get("nozzle_diameter", ""), "bed_type": job.summary.get("bed_type", ""),
            "provenance": job.provenance}


def _get(job_id: str) -> jobs.Job:
    job = jobs.JOBS.get(job_id)
    if not job:
        job = jobs.restore(job_id)
        if job: return job
        raise HTTPException(404, "Unknown job")
    return job


@app.get("/api/jobs/{job_id}", dependencies=[Depends(auth)])
def job_status(job_id: str):
    return _view(_get(job_id))


@app.get("/api/jobs/{job_id}/result", dependencies=[Depends(auth)])
def job_result(job_id: str):
    job = _get(job_id)
    if job.state != "done" or not job.result:
        raise HTTPException(409, "Job not finished")
    return FileResponse(job.result, filename=f"{job.title}.gcode.3mf")


@app.get("/api/jobs/{job_id}/preview", dependencies=[Depends(auth)])
def job_preview(job_id: str):
    job = _get(job_id)
    if job.state != "done" or not job.result:
        raise HTTPException(409, "Job not finished")
    png = threemf.plate_thumbnail(job.result, job.plate)
    if png is None:
        raise HTTPException(404, "No preview")
    return Response(png, media_type="image/png")


@app.get("/api/jobs/{job_id}/toolpath", dependencies=[Depends(auth)])
def job_toolpath(job_id: str, layer: int = Query(0, ge=0, le=10000)):
    job = _get(job_id)
    if job.state != "done" or not job.result: raise HTTPException(409, "Job not finished")
    try: return threemf.toolpath(job.result, job.plate, layer)
    except ValueError as e: raise HTTPException(422, str(e)) from e


class UploadRequest(BaseModel):
    printer_ip: str
    access_code: str


@app.post("/api/jobs/{job_id}/upload", dependencies=[Depends(auth)])
async def upload_to_printer(job_id: str, req: UploadRequest):
    """Push the sliced file to the printer over FTPS; the app then sends the MQTT print command."""
    job = _get(job_id)
    if job.state != "done" or not job.result:
        raise HTTPException(409, "Job not finished")
    remote = f"lantern_{job.id}.gcode.3mf"
    target(req.printer_ip)
    try:
        await asyncio.to_thread(printer_ftp.upload, req.printer_ip, req.access_code, job.result, remote)
    except Exception as e:
        raise HTTPException(502, f"Printer upload failed: {e}")
    return {"remote_name": remote, "md5": printer_ftp.md5(job.result), "subtask_name": job.title}


class PrinterRef(BaseModel):
    printer_ip: str
    access_code: str

    @field_validator("printer_ip")
    @classmethod
    def valid_target(cls, value): return target(value)


class PrinterOperation(PrinterRef):
    action: str
    path: str
    name: str = ""


@app.get("/api/firmware", dependencies=[Depends(auth)])
async def firmware_releases():
    return await firmware.releases()


@app.post("/api/firmware/stage", dependencies=[Depends(auth)])
async def stage_firmware(req: PrinterRef, version: str):
    releases = await firmware.releases()
    url = releases["urls"].get(version)
    if not url: raise HTTPException(404, "This version has no official offline package.")
    name = url.rsplit("/", 1)[-1]
    path = firmware.package_path(name)
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=path.parent) as tmp:
        local = Path(tmp) / name
        try:
            await firmware.download(url, local)
            await asyncio.to_thread(printer_ftp.upload, req.printer_ip, req.access_code, local, name)
        except (ValueError, httpx.HTTPError) as e:
            raise HTTPException(502, str(e)) from e
        except Exception as e:
            raise HTTPException(502, f"Firmware upload failed: {e}") from e
    return {"filename": name, "version": version}


@app.post("/api/printer/manage", dependencies=[Depends(auth)])
async def printer_manage(req: PrinterOperation):
    try:
        await asyncio.to_thread(printer_ftp.manage, req.printer_ip, req.access_code, req.action, req.path, req.name)
    except ValueError as e:
        raise HTTPException(422, str(e)) from e
    except Exception as e:
        raise HTTPException(502, f"Printer file operation failed: {e}")
    return {"ok": True}


@app.post("/api/printer/upload", dependencies=[Depends(auth)])
async def printer_upload(request: Request, ip: str, code: str, path: str = "/", filename: str = ""):
    target(ip)
    if not filename or Path(filename).name != filename or filename in (".", ".."):
        raise HTTPException(422, "Enter a file name.")
    folder = printer_ftp.safe_path(path)
    body = await request.body()
    if not body or len(body) > config.MAX_DOWNLOAD_BYTES:
        raise HTTPException(413, "Empty or oversized file")
    with tempfile.TemporaryDirectory(dir=config.DATA_DIR) as tmp:
        local = Path(tmp) / filename
        local.write_bytes(body)
        remote = (folder.rstrip("/") + "/" + filename).lstrip("/")
        try: await asyncio.to_thread(printer_ftp.upload, ip, code, local, remote)
        except Exception as e: raise HTTPException(502, f"Printer upload failed: {e}")
    return {"ok": True}


@app.post("/api/printer/files", dependencies=[Depends(auth)])
async def printer_files(req: PrinterRef, path: str = "/"):
    """List files on the printer's storage for the file browser."""
    try:
        return await asyncio.to_thread(printer_ftp.listdir, req.printer_ip, req.access_code, path)
    except Exception as e:
        raise HTTPException(502, f"Printer FTP failed: {e}")


@app.get("/api/camera/mjpeg", dependencies=[Depends(auth)])
async def camera(ip: str, code: str):
    """Transcode the printer's RTSPS stream to MJPEG so the app needs no video library."""
    target(ip)
    cmd = [
        "ffmpeg", "-loglevel", "error", "-rtsp_transport", "tcp",
        "-i", f"rtsps://bblp:{code}@{ip}:322/streaming/live/1",
        "-an", "-vf", "fps=8,scale=960:-1", "-q:v", "6", "-f", "mpjpeg", "-boundary_tag", "frame", "-",
    ]
    proc = await asyncio.create_subprocess_exec(*cmd, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE)
    errors: list[str] = []

    async def drain():
        while line := await proc.stderr.readline():
            errors.append(line.decode(errors="replace").strip().replace(code, "***"))
            del errors[:-5]

    drainer = asyncio.create_task(drain())

    async def stop():
        if proc.returncode is None:
            proc.kill()
        await proc.wait()
        await drainer

    # Wait for the first frame so a failed stream is reported instead of returning an empty 200.
    try:
        first = await asyncio.wait_for(proc.stdout.read(65536), CAMERA_START_TIMEOUT)
    except asyncio.TimeoutError:
        first = b""
    except BaseException:
        await stop()
        raise
    if not first:
        await stop()
        detail = "; ".join(errors) or "no video received from the printer"
        log.warning("Camera stream failed: %s", detail)
        raise HTTPException(502, f"Camera stream failed: {detail}")

    async def gen():
        try:
            yield first
            while chunk := await proc.stdout.read(65536):
                yield chunk
        finally:
            await stop()

    return StreamingResponse(gen(), media_type="multipart/x-mixed-replace; boundary=frame")


def _unzip(body: bytes, member: str) -> tuple[str, bytes]:
    """Pick the model out of a ZIP; 409 lists the choices when there is more than one."""
    try:
        with zipfile.ZipFile(io.BytesIO(body)) as z:
            names = jobs.zip_models(z)
            if not names:
                raise HTTPException(415, "The ZIP has no STL, 3MF or STEP file")
            if not member and len(names) > 1:
                raise HTTPException(409, {"choose": names})
            name = member or names[0]
            if name not in names:
                raise HTTPException(404, "That file is not in the ZIP")
            if z.getinfo(name).file_size > config.MAX_DOWNLOAD_BYTES:
                raise HTTPException(413, "Oversized file in ZIP")
            return Path(name).name, z.read(name)
    except ValueError as e:
        raise HTTPException(413, str(e)) from e
    except (zipfile.BadZipFile, RuntimeError, NotImplementedError) as e:  # corrupt or encrypted
        raise HTTPException(415, "The ZIP could not be opened") from e


def _archive_limit(body: bytes) -> None:
    if not zipfile.is_zipfile(io.BytesIO(body)): return
    with zipfile.ZipFile(io.BytesIO(body)) as z:
        if sum(i.file_size for i in z.infolist()) > config.MAX_ZIP_BYTES:
            raise HTTPException(413, "Archive expansion exceeds the proxy limit")


async def _model_upload(request: Request, filename: str, member: str) -> tuple[str, bytes]:
    body = await request.body()
    if not body or len(body) > config.MAX_DOWNLOAD_BYTES:
        raise HTTPException(413, "Empty or oversized file")
    _archive_limit(body)
    if filename.lower().endswith(".zip"):
        return _unzip(body, member)
    if not filename.lower().endswith(jobs.MODEL_SUFFIXES):
        raise HTTPException(415, "Only STL, 3MF, STEP or ZIP files can be sliced")
    return filename, body


def _png(data: bytes | None) -> str | None:
    return base64.b64encode(data).decode() if data else None


async def _upload(file: UploadFile) -> bytes:
    data = await file.read(config.MAX_DOWNLOAD_BYTES + 1)
    if not data or len(data) > config.MAX_DOWNLOAD_BYTES:
        raise HTTPException(413, "Empty or oversized file")
    _archive_limit(data)
    return data


@app.post("/api/models/mesh", dependencies=[Depends(auth)])
async def model_mesh(file: UploadFile = File(...)):
    data = await _upload(file)
    try:
        return {"objects": mesh.objects(data, file.filename or "")}
    except (ValueError, KeyError, zipfile.BadZipFile, ET.ParseError) as e:
        raise HTTPException(422, str(e)) from e


@app.post("/api/models/validate", dependencies=[Depends(auth)])
async def validate_model(file: UploadFile = File(...)):
    data = await _upload(file)
    try: return await asyncio.to_thread(mesh.validate, data, file.filename or "")
    except (ValueError, KeyError, zipfile.BadZipFile, ET.ParseError) as e: raise HTTPException(422, str(e)) from e


@app.post("/api/models/repair", dependencies=[Depends(auth)])
async def repair_model(file: UploadFile = File(...)):
    data = await _upload(file)
    try: return Response(await asyncio.to_thread(mesh.repair, data, file.filename or ""), media_type="application/octet-stream")
    except (ValueError, KeyError, zipfile.BadZipFile, ET.ParseError) as e: raise HTTPException(422, str(e)) from e


@app.post("/api/models/paint", dependencies=[Depends(auth)])
async def paint_model(file: UploadFile = File(...), colors: str = Form(...), support: bool = Form(False)):
    data = await _upload(file)
    try:
        return Response(mesh.paint(data, file.filename or "", json.loads(colors), support), media_type="application/vnd.ms-package.3dmanufacturing-3dmodel+xml",
                        headers={"Content-Disposition": 'attachment; filename="painted.3mf"'})
    except (ValueError, KeyError, zipfile.BadZipFile, ET.ParseError) as e:
        raise HTTPException(422, str(e)) from e


@app.post("/api/models/transform", dependencies=[Depends(auth)])
async def transform_model(file: UploadFile = File(...), edits: str = Form(...)):
    data = await _upload(file)
    try:
        return Response(mesh.transform(data, file.filename or "", json.loads(edits)), media_type="application/octet-stream")
    except (ValueError, KeyError, zipfile.BadZipFile, ET.ParseError) as e:
        raise HTTPException(422, str(e)) from e


@app.post("/api/models/project", dependencies=[Depends(auth)])
async def edit_project(file: UploadFile = File(...), operation: str = Form(...), plate: int = Form(1),
                       source: int = Form(1), object_id: int = Form(0), name: str = Form("")):
    data = await _upload(file)
    try:
        return Response(mesh.project(data, file.filename or "", operation, plate, source, object_id, name), media_type="application/octet-stream")
    except (ValueError, KeyError, zipfile.BadZipFile, ET.ParseError) as e:
        raise HTTPException(422, str(e)) from e


@app.post("/api/models/compare", dependencies=[Depends(auth)])
async def compare_models(left: UploadFile = File(...), right: UploadFile = File(...),
                         left_plate: int = Query(1, ge=1, le=36), right_plate: int = Query(1, ge=1, le=36)):
    a, b = await _upload(left), await _upload(right)
    with tempfile.TemporaryDirectory(dir=config.DATA_DIR) as tmp:
        l, r = Path(tmp) / "left.3mf", Path(tmp) / "right.3mf"
        l.write_bytes(a); r.write_bytes(b)
        try:
            return await asyncio.to_thread(threemf.compare, l, r, left_plate, right_plate)
        except ValueError as e:
            raise HTTPException(422, str(e)) from e


def _inspect(filename: str, body: bytes) -> dict:
    with tempfile.TemporaryDirectory(dir=config.DATA_DIR) as tmp:
        path = Path(tmp) / jobs._safe(filename)
        path.write_bytes(body)
        if path.suffix.lower() != ".3mf":
            return {"plates": [], "printer_model": ""}
        return {"plates": [p | {"thumbnail": _png(threemf.image(path, p["index"]))} for p in threemf.plates(path)],
                "printer_model": threemf.printer_model(path)}


@app.post("/api/models/inspect", dependencies=[Depends(auth)])
async def inspect_model(request: Request, filename: str, member: str = ""):
    """List the plates of an uploaded model before slicing it."""
    filename, body = await _model_upload(request, filename, member)
    return await asyncio.to_thread(_inspect, filename, body)


@app.post("/api/jobs/import", dependencies=[Depends(auth)])
async def import_job(request: Request, filename: str, title: str = "", machine: str = config.DEFAULT_MACHINE,
                     process: str = config.DEFAULT_PROCESS, filaments: str = config.DEFAULT_FILAMENT,
                     layer_height: float | None = None, infill: int | None = None,
                     supports: bool | None = None, walls: int | None = None, member: str = "", bed_type: str | None = None,
                     plate: int = Query(1, ge=1, le=36), arrange: bool = False, colors: str = "", advanced: str = "", custom_filament: str = ""):
    """Slice a file the user already has (e.g. downloaded from MakerWorld); the raw file is the request body."""
    filename, body = await _model_upload(request, filename, member)
    fl = [f for f in filaments.split(",") if f]
    process = profiles.machine_process(machine, process)
    custom = None
    if custom_filament:
        try: custom = profiles.custom(json.loads(custom_filament))
        except (ValueError, KeyError, TypeError) as e: raise HTTPException(422, str(e)) from e
    fl = [f if custom and f == custom.get("name") else profiles.machine_filament(machine, f) for f in fl]
    job = jobs.create(title or Path(filename).stem, fl)
    job.dir.mkdir(parents=True, exist_ok=True)
    src = job.dir / jobs._safe(filename)
    src.write_bytes(body)
    overrides = slicer.process_overrides(layer_height, infill, supports, walls, bed_type)
    if advanced:
        try: overrides.update(slicer.advanced_overrides(json.loads(advanced)))
        except (ValueError, TypeError) as e: raise HTTPException(422, str(e)) from e
    colors_list = [c for c in colors.split(",") if c]
    if any(not re.fullmatch(r"#[0-9a-fA-F]{6}", c) for c in colors_list) or len(colors_list) > 4 or colors_list and len(colors_list) != len(fl):
        raise HTTPException(422, "Provide one #RRGGBB colour per filament (up to four).")
    jobs.start(job, None, "", "", filename, machine, process, fl, overrides,
               src=src, plate=plate, arrange=arrange, colors=colors_list, custom_filament=custom)
    return _view(job)


@app.get("/api/hms/{attr}/{code}", dependencies=[Depends(auth)])
async def hms_lookup(attr: int, code: int):
    return await hms.lookup(attr, code)


async def _fetch_printer_file(ip: str, code: str, path: str) -> Path:
    target(ip)
    tmp = Path(tempfile.mkdtemp(dir=config.DATA_DIR)) / Path(path).name
    try:
        await asyncio.to_thread(printer_ftp.download, ip, code, path, tmp)
    except Exception as e:
        raise HTTPException(502, f"Printer download failed: {e}")
    return tmp


@app.post("/api/printer/file-info", dependencies=[Depends(auth)])
async def printer_file_info(req: PrinterRef, path: str, plate: int = 0):
    """Filaments and estimates of a sliced file on the printer, so the app can preview and map a reprint."""
    tmp = await _fetch_printer_file(req.printer_ip, req.access_code, path)
    try:
        available = threemf.gcode_plates(tmp)
        chosen = plate if plate in available else (available[0] if available else 1)
        return {"filament_info": threemf.filament_info(tmp, chosen), "md5": printer_ftp.md5(tmp),
                "plate": chosen, "plates": available, "preview": _png(threemf.plate_thumbnail(tmp, chosen)),
                **threemf.summary(tmp, chosen), **threemf.machine_settings(tmp, chosen)}
    finally:
        shutil.rmtree(tmp.parent, ignore_errors=True)


@app.post("/api/printer/objects", dependencies=[Depends(auth)])
async def printer_objects(req: PrinterRef, path: str, plate: int = 1):
    """Objects in the file being printed, for skipping one mid-print."""
    tmp = await _fetch_printer_file(req.printer_ip, req.access_code, path)
    try:
        return {"objects": await asyncio.to_thread(threemf.print_objects, tmp, plate)}
    finally:
        shutil.rmtree(tmp.parent, ignore_errors=True)


@app.get("/api/printer/thumbnail", dependencies=[Depends(auth)])
async def printer_thumbnail(ip: str, code: str, path: str, plate: int = 1):
    tmp = await _fetch_printer_file(ip, code, path)
    try:
        png = threemf.plate_thumbnail(tmp, plate)
    finally:
        shutil.rmtree(tmp.parent, ignore_errors=True)
    if png is None:
        raise HTTPException(404, "No thumbnail")
    return Response(png, media_type="image/png", headers={"Cache-Control": "max-age=86400"})


@app.get("/api/printer/download", dependencies=[Depends(auth)])
async def printer_download(ip: str, code: str, path: str):
    """Fetch a file (e.g. a timelapse MP4) from the printer so the phone can play it."""
    tmp = await _fetch_printer_file(ip, code, path)
    return FileResponse(tmp, filename=tmp.name, background=BackgroundTask(shutil.rmtree, tmp.parent, ignore_errors=True))
