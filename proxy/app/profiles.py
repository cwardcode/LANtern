"""Resolve OrcaSlicer system profiles (with `inherits` chains and `include` templates) into flat JSON files."""
import json
from functools import lru_cache
from pathlib import Path

from . import config


@lru_cache(maxsize=1)
def _index() -> dict[tuple[str, str], Path]:
    idx = {}
    for p in config.ORCA_PROFILES.glob("BBL/*/**/*.json"):
        try:
            name = json.loads(p.read_text()).get("name")
        except (OSError, ValueError):
            continue
        if name:
            idx[(p.relative_to(config.ORCA_PROFILES / 'BBL').parts[0], name)] = p
    return idx


def list_profiles(kind: str) -> list[str]:
    return sorted(n for (k, n) in _index() if k == kind)


def public_profile(kind: str, name: str) -> dict:
    if kind not in ("machine", "process", "filament"): raise ValueError("Unsupported profile kind.")
    data = resolve(kind, name)
    return {"kind": kind, "name": name, "data": data}


def machine_process(machine: str, requested: str) -> str:
    if "X1" in machine or requested != config.DEFAULT_PROCESS:
        return requested
    suffix = "A1M" if "A1 mini" in machine else "A1" if "A1" in machine else "P1P" if "P1S" in machine or "P1P" in machine else ""
    if suffix:
        candidate = f"0.20mm Standard @BBL {suffix}"
        if ("process", candidate) in _index():
            return candidate
    return requested


def machine_filament(machine: str, name: str) -> str:
    if "X1" in machine or not name.endswith("@BBL X1C"):
        return name
    suffix = "A1M" if "A1 mini" in machine else "A1" if "A1" in machine else "P1S" if "P1S" in machine else "P1P" if "P1P" in machine else ""
    if suffix:
        candidate = name.removesuffix("@BBL X1C") + "@BBL " + suffix
        if ("filament", candidate) in _index(): return candidate
        for nozzle in ("0.4 nozzle", "0.2 nozzle", "0.6 nozzle", "0.8 nozzle"):
            if nozzle in machine:
                specific = candidate + " " + nozzle
                if ("filament", specific) in _index(): return specific
                break
        if suffix == "P1S":
            candidate = name.removesuffix("@BBL X1C") + "@BBL P1P"
            if ("filament", candidate) in _index(): return candidate
        generic = name.removesuffix(" @BBL X1C")
        if ("filament", generic) in _index(): return generic
    return name


def resolve(kind: str, name: str) -> dict:
    path = _index().get((kind, name))
    if path is None:
        raise KeyError(f"Unknown {kind} profile: {name}")
    data = json.loads(path.read_text())
    parent = data.get("inherits")
    merged = resolve(kind, parent) if parent else {}
    # Machine G-code (homing, AMS load, filament change) lives in separate `include` templates.
    for template in data.get("include", []):
        included = resolve(kind, template)
        merged.update({k: v for k, v in included.items() if k not in ("name", "type", "from", "instantiation")})
    merged.update({k: v for k, v in data.items() if k not in ("inherits", "include")})
    return merged


def write_flat(kind: str, name: str, dest: Path, overrides: dict | None = None) -> Path:
    data = resolve(kind, name)
    data.update(overrides or {})
    dest.write_text(json.dumps(data))
    return dest


def custom(data: dict) -> dict:
    if not isinstance(data, dict): raise ValueError("Custom profile must be a JSON object.")
    if isinstance(data.get("data"), dict):
        data = data["data"] | ({"name": data["name"]} if "name" in data else {})
    data = dict(data)
    name = data.get("name")
    if not isinstance(name, str) or not name.strip(): raise ValueError("Custom profile needs a name.")
    parent = data.get("inherits")
    if parent:
        if not isinstance(parent, str): raise ValueError("Invalid inherited profile.")
        data = resolve("filament", parent) | data
    if not any(k in data for k in ("filament_type","nozzle_temperature","filament_settings_id","inherits")):
        raise ValueError("This does not look like an Orca filament profile.")
    if any(k in data for k in ("gcode_flavor","machine_start_gcode","machine_end_gcode")):
        raise ValueError("Machine profiles are not supported here.")
    data.pop("inherits",None)
    data["name"] = name
    return data
