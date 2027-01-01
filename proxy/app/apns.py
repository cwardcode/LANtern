"""Apple push for Live Activities, so the Lock Screen keeps updating while the app is closed."""
import json
import hashlib
import logging
import re
import threading
import time
from pathlib import Path

import httpx
import jwt

from . import config, operations

log = logging.getLogger("lantern.apns")

KINDS = ("start", "update")
_LOCK = threading.Lock()


def enabled() -> bool:
    return bool(config.APNS_KEY_ID and config.APNS_TEAM_ID and Path(config.APNS_KEY_FILE).is_file())


def _file() -> Path:
    return config.DATA_DIR / "push_tokens.json"


def _load() -> dict:
    try:
        return json.loads(_file().read_text())
    except (OSError, ValueError):
        return {}


def _status_file() -> Path:
    return config.DATA_DIR / "push_status.json"


def _status() -> dict:
    try: return json.loads(_status_file().read_text())
    except (OSError, ValueError): return {}


def _record(kind: str, event: str, serial: str = "", token: str = "", detail: str = "") -> None:
    with _LOCK:
        data = _status(); entry = data.setdefault(serial, {}).setdefault(kind, {})
        entry[event] = time.time()
        if token: entry["fingerprint"] = hashlib.sha256(token.encode()).hexdigest()[:12]
        if detail: entry["detail"] = detail
        if event == "invalidated": entry["invalidated_count"] = entry.get("invalidated_count", 0) + 1
        if event == "success": entry.pop("detail", None)
        target = _status_file(); temp = target.with_suffix(".tmp")
        temp.write_text(json.dumps(data)); temp.chmod(0o600); temp.replace(target)


def diagnostics(serial: str = "") -> dict:
    data = _status()
    with _LOCK:
        scoped = data.get(serial, {}) if serial else {}
        return {"enabled": enabled(), "sandbox": config.APNS_SANDBOX,
                "tokens": {k: len(available_tokens(k, serial)) for k in KINDS},
                "kinds": {k: scoped.get(k, {}) for k in KINDS}, "delivery_confirmed": False,
                "guidance": "A successful Apple response confirms acceptance, not display on an iPhone. Check iPhone notification and Live Activity permissions if it never appears."}


def tokens(kind: str, serial: str = "") -> list[str]:
    data = _load()
    return data.get("scoped", {}).get(serial, {}).get(kind, []) if serial else data.get(kind, [])


def available_tokens(kind: str, serial: str = "") -> list[str]:
    found = tokens(kind, serial)
    return found or (tokens(kind) if serial and serial == config.PRINTER_SERIAL else [])


def register(kind: str, token: str, serial: str = "") -> None:
    if kind not in KINDS or not re.fullmatch(r"[0-9a-fA-F]{32,400}", token):
        raise ValueError("Invalid push token")
    if serial and not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", serial):
        raise ValueError("Invalid printer serial")
    with _LOCK:
        data = _load()
        target = data.setdefault("scoped", {}).setdefault(serial, {}) if serial else data
        # Newest last; a phone rotates tokens, so keep only a few.
        target[kind] = ([t for t in target.get(kind, []) if t != token] + [token])[-5:]
        _file().write_text(json.dumps(data))
    _record(kind, "registered", serial, token)


def forget(kind: str, token: str | None = None, serial: str = "") -> None:
    with _LOCK:
        data = _load()
        target = data.setdefault("scoped", {}).setdefault(serial, {}) if serial else data
        target[kind] = [t for t in target.get(kind, []) if token and t != token]
        _file().write_text(json.dumps(data))


def content_state(state: dict) -> dict:
    """Must match `PrintActivityAttributes.ContentState` in the app."""
    def number(key):
        try:
            return int(float(state.get(key, 0)))
        except (TypeError, ValueError):
            return 0

    return {"percent": number("mc_percent"), "remainingMinutes": number("mc_remaining_time"),
            "state": str(state.get("gcode_state", "")), "layer": number("layer_num"),
            "totalLayers": number("total_layer_num")}


def payload(event: str, state: dict, now: float | None = None) -> dict:
    now = int(now or time.time())
    aps = {"timestamp": now, "event": event, "content-state": content_state(state)}
    name = str(state.get("subtask_name") or "Print")
    if event == "start":
        attributes = {"jobName": name}
        if state.get("printer_serial"): attributes["printerSerial"] = state["printer_serial"]
        if state.get("printer_name"): attributes["printerName"] = state["printer_name"]
        aps |= {"attributes-type": "PrintActivityAttributes", "attributes": attributes,
                "alert": {"title": "Print started", "body": name}}
    elif event == "end":
        aps["dismissal-date"] = now + 600
        if state.get("gcode_state") == "FINISH": aps["alert"] = {"title": "Print finished", "body": name}
        elif state.get("gcode_state") == "FAILED": aps["alert"] = {"title": "Print failed", "body": name}
    elif state.get("gcode_state") == "PAUSE" and state.get("notify"):
        aps["alert"] = {"title": "Print paused", "body": name}
    return {"aps": aps}


class APNs:
    def __init__(self, serial: str = ""):
        self._jwt, self._issued = "", 0.0
        self.serial = serial

    def _auth(self) -> str:
        # Apple rejects tokens older than an hour and throttles ones refreshed too often.
        if time.time() - self._issued > 2400:
            self._issued = time.time()
            self._jwt = jwt.encode({"iss": config.APNS_TEAM_ID, "iat": int(self._issued)},
                                   Path(config.APNS_KEY_FILE).read_text(), algorithm="ES256",
                                   headers={"kid": config.APNS_KEY_ID})
        return self._jwt

    def send(self, kind: str, event: str, state: dict, priority: int = 10) -> None:
        targets = available_tokens(kind, self.serial)
        if not enabled() or not targets:
            return
        host = "api.sandbox.push.apple.com" if config.APNS_SANDBOX else "api.push.apple.com"
        try:
            headers = {"authorization": f"bearer {self._auth()}", "apns-push-type": "liveactivity",
                       "apns-topic": f"{config.APNS_BUNDLE_ID}.push-type.liveactivity", "apns-priority": str(priority)}
        except (OSError, ValueError) as e:
            _record(kind, "failure", self.serial, detail=f"Proxy signing failed: {type(e).__name__}")
            raise
        body = payload(event, state)
        with httpx.Client(http2=True, timeout=10) as client:
            for token in targets:
                _record(kind, "attempt", self.serial, token)
                try:
                    r = client.post(f"https://{host}/3/device/{token}", headers=headers, json=body)
                except httpx.HTTPError as e:
                    log.warning("APNs delivery failed: %s", type(e).__name__)
                    _record(kind, "failure", self.serial, token, f"Proxy could not reach Apple: {type(e).__name__}")
                    operations.event("apns", "Delivery failed", False)
                    continue
                if r.status_code == 410 or "BadDeviceToken" in r.text:
                    _record(kind, "invalidated", self.serial, token, "Apple rejected the device token; reopen LANtern to register a fresh token.")
                    forget(kind, token, self.serial)
                    operations.event("apns", "Device token invalidated", False)
                elif r.status_code != 200:
                    log.warning("APNs rejected a push: HTTP %s %s", r.status_code, r.text[:200])
                    _record(kind, "failure", self.serial, token, f"Apple rejected the push: HTTP {r.status_code}")
                    operations.event("apns", f"Rejected: HTTP {r.status_code}", False)
                else:
                    _record(kind, "success", self.serial, token)
                    operations.event("apns", "Delivery sent")


class LiveActivityPusher:
    """Turns merged printer states into start/update/end pushes, at a rate Apple tolerates."""

    ACTIVE = ("PREPARE", "RUNNING", "PAUSE")
    INTERVAL = 30
    START_DELAY = 20

    def __init__(self, sender: APNs | None = None, clock=time.time, submit=None, serial: str = "", name: str = ""):
        self.sender = sender or APNs(serial)
        self.serial, self.name = serial, name
        self.clock = clock
        self.submit = submit or self._queue
        self.last_state, self.last_progress, self.last_sent = None, None, 0.0
        self.start_due: float | None = None
        self._worker = None

    def _queue(self, *args) -> None:
        if self._worker is None:
            from concurrent.futures import ThreadPoolExecutor
            self._worker = ThreadPoolExecutor(max_workers=1)  # keeps pushes in order, off the MQTT thread
        self._worker.submit(self._send, *args)

    def _send(self, *args) -> None:
        try:
            self.sender.send(*args)
        except Exception as e:
            log.warning("APNs delivery failed: %s", type(e).__name__)

    def handle(self, state: dict) -> None:
        status = state.get("gcode_state")
        if status is None or not enabled():
            return
        if self.serial: state = state | {"printer_serial": self.serial, "printer_name": self.name}
        now = self.clock()
        progress = (state.get("mc_percent"), state.get("layer_num"))
        was, active = self.last_state, status in self.ACTIVE
        if active and was is not None and was not in self.ACTIVE:
            forget("update", serial=self.serial)  # tokens belong to the previous activity
            # Give an open app the chance to create the activity itself, to avoid a duplicate.
            self.start_due = now + self.START_DELAY
        if self.start_due and now >= self.start_due:
            self.start_due = None
            if active and not available_tokens("update", self.serial):
                self.submit("start", "start", dict(state), 10)
        if was in self.ACTIVE and not active:
            self.start_due = None
            self.submit("update", "end", dict(state), 10)
        elif active and status != was:
            self.submit("update", "update", dict(state) | {"notify": True}, 10)
            self.last_sent, self.last_progress = now, progress
        elif active and progress != self.last_progress and now - self.last_sent >= self.INTERVAL:
            self.submit("update", "update", dict(state), 5)
            self.last_sent, self.last_progress = now, progress
        self.last_state = status
