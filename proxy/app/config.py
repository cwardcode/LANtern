import os
import json
from pathlib import Path

DATA_DIR = Path(os.getenv("DATA_DIR", "/tmp/lantern"))
ORCA_BIN = os.getenv("ORCA_BIN", "/opt/orca/AppRun")
ORCA_PROFILES = Path(os.getenv("ORCA_PROFILES", "/opt/orca/resources/profiles"))
API_TOKEN = os.getenv("LANTERN_TOKEN", "")
THINGIVERSE_TOKEN = os.getenv("THINGIVERSE_TOKEN", "")
MMF_KEY = os.getenv("MYMINIFACTORY_KEY", "")
CULTS_USER = os.getenv("CULTS3D_USER", "")
CULTS_KEY = os.getenv("CULTS3D_KEY", "")
# Optional always-on monitoring (push notifications + Home Assistant)
PRINTER_IP = os.getenv("PRINTER_IP", "")
PRINTER_SERIAL = os.getenv("PRINTER_SERIAL", "")
PRINTER_CODE = os.getenv("PRINTER_ACCESS_CODE", "")
def printer_configs() -> list[dict]:
    """Additional same-server monitors; primary remains compatible with the original .env variables."""
    extra = os.getenv("PRINTERS_JSON", "")
    if extra:
        data = json.loads(extra)
        if not isinstance(data, list) or any(not isinstance(p, dict) or not all(p.get(k) for k in ("ip", "serial", "code")) for p in data):
            raise ValueError("PRINTERS_JSON must be a list of objects with ip, serial and code")
    else:
        data = []
    primary = {"ip": PRINTER_IP, "serial": PRINTER_SERIAL, "code": PRINTER_CODE} if PRINTER_IP and PRINTER_SERIAL and PRINTER_CODE else None
    out = [primary] if primary else []
    for item in data:
        if not any(p["serial"] == item["serial"] for p in out): out.append(item)
    return out
NTFY_URL = os.getenv("NTFY_URL", "")  # e.g. https://ntfy.sh/my-secret-topic
HA_WEBHOOK_URL = os.getenv("HA_WEBHOOK_URL", "")
HA_MQTT_HOST = os.getenv("HA_MQTT_HOST", "")
HA_MQTT_PORT = int(os.getenv("HA_MQTT_PORT") or "1883")
HA_MQTT_USER = os.getenv("HA_MQTT_USER", "")
HA_MQTT_PASSWORD = os.getenv("HA_MQTT_PASSWORD", "")
# Attach a camera frame to ntfy alerts (the image goes to your ntfy server).
NTFY_SNAPSHOT = os.getenv("NTFY_SNAPSHOT", "true").lower() not in ("false", "0", "no")
JOURNAL_CAPTURE = os.getenv("JOURNAL_CAPTURE", "false").lower() in ("true", "1", "yes")
# Optional Live Activity push: an APNs auth key from your Apple developer account.
APNS_KEY_FILE = os.getenv("APNS_KEY_FILE") or str(DATA_DIR / "apns.p8")
APNS_KEY_ID = os.getenv("APNS_KEY_ID", "")
APNS_TEAM_ID = os.getenv("APNS_TEAM_ID", "")
APNS_BUNDLE_ID = os.getenv("APNS_BUNDLE_ID") or "com.cwardcode.lantern"
APNS_SANDBOX = os.getenv("APNS_SANDBOX", "true").lower() not in ("false", "0", "no")  # true for Xcode installs
SLICE_TIMEOUT = int(os.getenv("SLICE_TIMEOUT", "600"))
MAX_DOWNLOAD_BYTES = int(os.getenv("MAX_DOWNLOAD_MB", "200")) * 1024 * 1024
MAX_ZIP_BYTES = int(os.getenv("MAX_ZIP_MB", "500")) * 1024 * 1024
MAX_JOB_COUNT = int(os.getenv("MAX_JOB_COUNT", "50"))
MAX_CACHE_BYTES = int(os.getenv("MAX_CACHE_MB", "1024")) * 1024 * 1024
MAX_JOURNAL_BYTES = int(os.getenv("MAX_JOURNAL_MB", "256")) * 1024 * 1024
SLICER_CONCURRENCY = int(os.getenv("SLICER_CONCURRENCY", "2"))
PRINTER_TARGETS = [s.strip() for s in os.getenv("PRINTER_TARGETS", "").split(",") if s.strip()]
ALLOW_UNAUTHENTICATED = os.getenv("ALLOW_UNAUTHENTICATED", "false").lower() in ("true", "1", "yes")

DEFAULT_BED_TYPE = os.getenv("DEFAULT_BED_TYPE", "Textured PEI Plate")
DEFAULT_MACHINE = os.getenv("DEFAULT_MACHINE", "Bambu Lab X1 Carbon 0.4 nozzle")
DEFAULT_PROCESS = os.getenv("DEFAULT_PROCESS", "0.20mm Standard @BBL X1C")
DEFAULT_FILAMENT = os.getenv("DEFAULT_FILAMENT", "Bambu PLA Basic @BBL X1C")

DATA_DIR.mkdir(parents=True, exist_ok=True)

def apply_overrides() -> None:
    from .operations import read
    for key, value in read().items():
        if key in {"SLICER_CONCURRENCY","MAX_JOB_COUNT","MAX_CACHE_MB","MAX_JOURNAL_MB","MAX_ZIP_MB"}:
            try:
                if key == "SLICER_CONCURRENCY": globals()[key] = int(value)
                elif key == "MAX_JOB_COUNT": globals()[key] = int(value)
                else: globals()[key.replace("_MB","_BYTES")] = int(value) * 1024 * 1024
            except ValueError: continue
        elif key in {"NTFY_SNAPSHOT","JOURNAL_CAPTURE"}: globals()[key] = value.lower() in {"true","1","yes"}
        elif key in {"THINGIVERSE_TOKEN","MYMINIFACTORY_KEY","CULTS3D_KEY","CULTS3D_USER","NTFY_URL","HA_WEBHOOK_URL","HA_MQTT_HOST","HA_MQTT_USER","HA_MQTT_PASSWORD"}:
            globals()[{"MYMINIFACTORY_KEY":"MMF_KEY","CULTS3D_KEY":"CULTS_KEY","CULTS3D_USER":"CULTS_USER"}.get(key,key)] = value
        elif key == "HA_MQTT_PORT":
            try: globals()[key] = int(value)
            except ValueError: continue

apply_overrides()
