"""Safe service configuration and recent operational events."""
import json
import os
import shlex
import threading
import time
from pathlib import Path

SETTINGS = {
    "SLICER_CONCURRENCY": ("int", 1, 16), "MAX_JOB_COUNT": ("int", 1, 500),
    "MAX_CACHE_MB": ("int", 64, 10000), "MAX_JOURNAL_MB": ("int", 1, 10000),
    "MAX_ZIP_MB": ("int", 1, 5000), "NTFY_SNAPSHOT": ("bool",), "JOURNAL_CAPTURE": ("bool",),
    "THINGIVERSE_TOKEN": ("secret",), "MYMINIFACTORY_KEY": ("secret",), "CULTS3D_KEY": ("secret",),
    "CULTS3D_USER": ("text",), "NTFY_URL": ("text",), "HA_WEBHOOK_URL": ("text",),
    "HA_MQTT_HOST": ("text",), "HA_MQTT_PORT": ("int", 1, 65535), "HA_MQTT_USER": ("text",),
    "HA_MQTT_PASSWORD": ("secret",),
}
_lock = threading.Lock()
_events = []


def event(kind: str, detail: str, success: bool = True) -> None:
    with _lock:
        _load_events()
        _events.insert(0, {"time": time.time(), "kind": kind, "detail": detail, "success": success})
        del _events[100:]
        if path := _event_file():
            try:
                path.parent.mkdir(parents=True, exist_ok=True)
                tmp = path.with_suffix(".tmp")
                tmp.write_text(json.dumps(_events)); tmp.chmod(0o600); tmp.replace(path)
            except OSError:
                import logging
                logging.getLogger(__name__).exception("Unable to persist admin service events")


def events() -> list[dict]:
    with _lock:
        _load_events()
        return list(_events)


def _load_events() -> None:
    if not _events and (path := _event_file()) and path.is_file():
        try:
            data = json.loads(path.read_text())
            if isinstance(data, list): _events.extend(item for item in data if isinstance(item, dict))
        except (OSError, ValueError):
            import logging
            logging.getLogger(__name__).exception("Unable to read admin service events")


def _event_file() -> Path | None:
    from . import config
    return config.DATA_DIR / "admin-events.json"


def env_file() -> Path | None:
    value = os.getenv("LANTERN_ENV_FILE")
    return Path(value) if value else None


def read() -> dict:
    path = env_file()
    if path is None or not path.exists(): return {}
    out = {}
    for line in path.read_text().splitlines():
        if "=" in line and not line.lstrip().startswith("#"):
            key, value = line.split("=", 1)
            parts = shlex.split(value, comments=True)
            out[key.strip()] = " ".join(parts)
    return out


def mask(value: str) -> str:
    for key in ("LANTERN_TOKEN","LANTERN_ADMIN_TOKEN","PRINTER_ACCESS_CODE","THINGIVERSE_TOKEN","MYMINIFACTORY_KEY","CULTS3D_KEY","HA_MQTT_PASSWORD"):
        secret = read().get(key, os.getenv(key, ""))
        if secret: value = value.replace(secret, "[redacted]")
    return value


def visible() -> dict:
    values = read()
    return {k: {"value": "" if rule[0] == "secret" else values.get(k, os.getenv(k, "")),
                "configured": bool(values.get(k, os.getenv(k, ""))), "secret": rule[0] == "secret"}
            for k, rule in SETTINGS.items()}


def save(values: dict) -> None:
    path = env_file()
    if path is None: raise ValueError("Set LANTERN_ENV_FILE to enable editing; restart after saving.")
    if not isinstance(values, dict): raise ValueError("Settings must be an object.")
    current = read()
    for key, value in values.items():
        if key not in SETTINGS: raise ValueError("Unsupported setting.")
        rule = SETTINGS[key]
        if rule[0] == "int" and (not isinstance(value, (str,int)) or not str(value).isdigit() or not rule[1] <= int(value) <= rule[2]):
            raise ValueError(f"{key} must be between {rule[1]} and {rule[2]}.")
        if rule[0] == "bool" and str(value).lower() not in {"true","false"}: raise ValueError(f"{key} must be true or false.")
        if not isinstance(value, (str,int,bool)) or "\n" in str(value) or "\r" in str(value): raise ValueError("Invalid value.")
        if rule[0] == "secret" and not str(value): continue
        current[key] = str(value)
    path.parent.mkdir(parents=True, exist_ok=True)
    lines = path.read_text().splitlines(keepends=True) if path.exists() else []
    seen = set()
    for i, line in enumerate(lines):
        if "=" in line and not line.lstrip().startswith("#"):
            key = line.split("=", 1)[0].strip()
            if key in values and key in current and (SETTINGS[key][0] != "secret" or values[key]):
                lines[i] = f"{key}={shlex.quote(current[key])}\n"; seen.add(key)
    for key in current:
        if key not in seen and key in values and (SETTINGS[key][0] != "secret" or values[key]):
            lines.append(f"{key}={shlex.quote(current[key])}\n")
    target = path.with_name(path.name + ".new")
    target.write_text("".join(lines))
    target.chmod(0o600); target.replace(path)
    event("configuration", "Settings saved; restart required.")
