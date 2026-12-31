import asyncio
import json
import shutil
import zipfile
from pathlib import Path

from . import config, profiles


class SliceError(RuntimeError):
    pass


PROJECT_SETTINGS = "Metadata/project_settings.config"


def _is_auto(value) -> bool:
    values = value if isinstance(value, list) else [value]
    return bool(values) and all(str(v) == "-1" for v in values)


def sanitize_3mf(model: Path, dest: Path) -> Path:
    """Drop Bambu Studio's "-1" (auto) settings, which OrcaSlicer rejects as out of range.

    Returns the original path if nothing needs changing.
    """
    if model.suffix.lower() != ".3mf":
        return model
    try:
        with zipfile.ZipFile(model) as src:
            settings = json.loads(src.read(PROJECT_SETTINGS))
            cleaned = {k: v for k, v in settings.items() if not _is_auto(v)}
            if len(cleaned) == len(settings):
                return model
            with zipfile.ZipFile(dest, "w", zipfile.ZIP_DEFLATED) as out:
                for item in src.infolist():
                    data = json.dumps(cleaned) if item.filename == PROJECT_SETTINGS else src.read(item)
                    out.writestr(item.filename, data)
    except (KeyError, ValueError, zipfile.BadZipFile):
        return model  # no project settings, or unreadable: let OrcaSlicer report it
    return dest


async def slice_model(model: Path, outdir: Path, machine: str, process: str, filaments: list[str],
                      overrides: dict | None = None, plate: int = 1, arrange: bool = False, colors: list[str] | None = None) -> Path:
    """Slice an STL/3MF/STEP with OrcaSlicer's CLI and return the .gcode.3mf path."""
    work = outdir / "profiles"
    work.mkdir(parents=True, exist_ok=True)
    try:
        m = profiles.write_flat("machine", machine, work / "machine.json")
        p = profiles.write_flat("process", process, work / "process.json", overrides)
        fl = [profiles.write_flat("filament", f, work / f"filament{i}.json") for i, f in enumerate(filaments)]
    except KeyError as e:
        raise SliceError(str(e)) from e

    out_name = "result.gcode.3mf"
    cmd = [
        "xvfb-run", "-a", config.ORCA_BIN,
        "--slice", str(plate),
        *(["--arrange", "1"] if arrange else []),
        "--allow-newer-file",
        "--outputdir", str(outdir),
        "--export-3mf", out_name,
        "--load-settings", f"{m};{p}",
        "--load-filaments", ";".join(str(f) for f in fl),
        *(["--filament-colour", ";".join(colors)] if colors else []),
        str(await asyncio.to_thread(sanitize_3mf, model, work / model.name)),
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


def process_overrides(layer_height: float | None = None, infill: int | None = None,
                      supports: bool | None = None, walls: int | None = None,
                      bed_type: str | None = None) -> dict:
    """Translate user-facing slice options into OrcaSlicer process keys."""
    # Always set: OrcaSlicer otherwise assumes a Cool Plate and a much colder bed.
    o: dict = {"curr_bed_type": bed_type or config.DEFAULT_BED_TYPE}
    if layer_height:
        o["layer_height"] = f"{layer_height:g}"
    if infill is not None:
        o["sparse_infill_density"] = f"{max(0, min(100, infill))}%"
    if supports is not None:
        o["enable_support"] = "1" if supports else "0"
    if walls:
        o["wall_loops"] = str(walls)
    return o
