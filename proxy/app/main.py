import asyncio
import itertools

from fastapi import Depends, FastAPI, Header, HTTPException
from fastapi.responses import FileResponse, StreamingResponse, StreamingResponse
from pydantic import BaseModel, Field

from . import config, jobs, printer_ftp, profiles
from .providers import all_providers

app = FastAPI(title="LANtern proxy")


def auth(authorization: str = Header(default=""), token: str = ""):
    # `token` query param lets AsyncImage-style viewers authenticate without custom headers.
    if config.API_TOKEN and authorization != f"Bearer {config.API_TOKEN}" and token != config.API_TOKEN:
        raise HTTPException(401, "Invalid token")


@app.get("/health")
def health():
    return {"ok": True, "providers": list(all_providers())}


@app.get("/api/profiles", dependencies=[Depends(auth)])
def get_profiles():
    return {
        "machines": profiles.list_profiles("machine"),
        "processes": profiles.list_profiles("process"),
        "filaments": profiles.list_profiles("filament"),
        "defaults": {"machine": config.DEFAULT_MACHINE, "process": config.DEFAULT_PROCESS, "filament": config.DEFAULT_FILAMENT},
    }


@app.get("/api/search", dependencies=[Depends(auth)])
async def search(q: str = "", page: int = 1, sort: str = "relevant", nsfw: bool = False, providers: str = ""):
    """Search or browse (empty q) across all enabled sites, interleaving results."""
    avail = all_providers()
    names = [n for n in providers.split(",") if n in avail] or list(avail)

    async def one(n):
        try:
            return await avail[n].search(q, page, sort, nsfw)
        except Exception:
            return []

    results = await asyncio.gather(*(one(n) for n in names))
    return [r for group in itertools.zip_longest(*results) for r in group if r]


@app.get("/api/models/{provider}/{model_id}/files", dependencies=[Depends(auth)])
async def model_files(provider: str, model_id: str):
    prov = all_providers().get(provider)
    if not prov:
        raise HTTPException(404, "Unknown provider")
    return await prov.files(model_id)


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


@app.post("/api/jobs", dependencies=[Depends(auth)])
async def create_job(req: JobRequest):
    if req.provider not in all_providers():
        raise HTTPException(404, "Unknown provider")
    job = jobs.create(req.title, req.filaments)
    jobs.start(job, req.provider, req.model_id, req.file_id, req.file_name, req.machine, req.process, req.filaments)
    return _view(job)


def _view(job: jobs.Job):
    return {"id": job.id, "state": job.state, "error": job.error, "title": job.title, "filaments": job.filaments, "filament_info": job.filament_info}


def _get(job_id: str) -> jobs.Job:
    job = jobs.JOBS.get(job_id)
    if not job:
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
    try:
        await asyncio.to_thread(printer_ftp.upload, req.printer_ip, req.access_code, job.result, remote)
    except Exception as e:
        raise HTTPException(502, f"Printer upload failed: {e}")
    return {"remote_name": remote, "md5": printer_ftp.md5(job.result), "subtask_name": job.title}


class PrinterRef(BaseModel):
    printer_ip: str
    access_code: str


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
    cmd = [
        "ffmpeg", "-loglevel", "error", "-rtsp_transport", "tcp",
        "-i", f"rtsps://bblp:{code}@{ip}:322/streaming/live/1",
        "-an", "-vf", "fps=8,scale=960:-1", "-q:v", "6", "-f", "mpjpeg", "-boundary_tag", "frame", "-",
    ]
    proc = await asyncio.create_subprocess_exec(*cmd, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL)

    async def gen():
        try:
            while chunk := await proc.stdout.read(65536):
                yield chunk
        finally:
            if proc.returncode is None:
                proc.kill()
                await proc.wait()

    return StreamingResponse(gen(), media_type="multipart/x-mixed-replace; boundary=frame")
