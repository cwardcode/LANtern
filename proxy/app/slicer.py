import asyncio
import shutil
from pathlib import Path

from . import config, profiles


class SliceError(RuntimeError):
    pass


async def slice_model(model: Path, outdir: Path, machine: str, process: str, filaments: list[str]) -> Path:
    """Slice an STL/3MF/STEP with OrcaSlicer's CLI and return the .gcode.3mf path."""
    work = outdir / "profiles"
    work.mkdir(parents=True, exist_ok=True)
    try:
        m = profiles.write_flat("machine", machine, work / "machine.json")
        p = profiles.write_flat("process", process, work / "process.json")
        fl = [profiles.write_flat("filament", f, work / f"filament{i}.json") for i, f in enumerate(filaments)]
    except KeyError as e:
        raise SliceError(str(e)) from e

    out_name = "result.gcode.3mf"
    cmd = [
        "xvfb-run", "-a", config.ORCA_BIN,
        "--slice", "1",
        "--allow-newer-file",
        "--outputdir", str(outdir),
        "--export-3mf", out_name,
        "--load-settings", f"{m};{p}",
        "--load-filaments", ";".join(str(f) for f in fl),
        str(model),
    ]
    proc = await asyncio.create_subprocess_exec(*cmd, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.STDOUT)
    try:
        log, _ = await asyncio.wait_for(proc.communicate(), timeout=config.SLICE_TIMEOUT)
    except asyncio.TimeoutError:
        proc.kill()
        raise SliceError("Slicing timed out")
    result = outdir / out_name
    if proc.returncode != 0 or not result.exists():
        tail = log.decode(errors="replace")[-800:]
        raise SliceError(f"OrcaSlicer failed (exit {proc.returncode}): {tail}")
    shutil.rmtree(work, ignore_errors=True)
    return result
