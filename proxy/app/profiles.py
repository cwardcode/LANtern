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
