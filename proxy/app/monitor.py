"""Always-on printer watcher: push notifications (ntfy), Home Assistant webhook and MQTT discovery."""
import json
import logging
import ssl
import subprocess
import threading
import time

import httpx
import paho.mqtt.client as mqtt

from . import apns, config, journal, printer_ftp
from . import operations

log = logging.getLogger("lantern.monitor")
MONITORS = {}


def merge_report(state: dict, report: dict) -> dict:
    """Bambu reports are incremental; fold the keys we care about into `state`."""
    p = report.get("print")
    if not isinstance(p, dict):
        return state
    for k in ("gcode_state", "mc_percent", "mc_remaining_time", "nozzle_temper", "bed_temper",
              "chamber_temper", "subtask_name", "layer_num", "total_layer_num", "stg_cur"):
        if k in p:
            state[k] = p[k]
    try:  # newer firmware reports the chamber only here; high 16 bits hold the target
        state["chamber_temper"] = int(p["device"]["ctc"]["info"]["temp"]) & 0xFFFF
    except (KeyError, TypeError, ValueError):
        pass
    if "hms" in p:
        state["hms"] = p["hms"]
    return state


def detect_events(old: dict, new: dict) -> list[tuple[str, str]]:
    """Return (title, body) notifications for state transitions between two merged states."""
    events = []
    a, b, name = old.get("gcode_state"), new.get("gcode_state"), new.get("subtask_name", "")
    if a != b and a is not None:
        if a == "RUNNING" and b == "FINISH":
            events.append(("Print finished", name))
        elif b == "FAILED":
            events.append(("Print failed", name))
        elif a == "RUNNING" and b == "PAUSE":
            events.append(("Print paused", f"{name}: the printer needs attention"))
    old_hms = {(h.get("attr"), h.get("code")) for h in old.get("hms", [])}
    for h in new.get("hms", []) if "hms" in old else []:  # skip the initial snapshot
        if (h.get("attr"), h.get("code")) not in old_hms:
            events.append(("Printer alert", f"HMS {h.get('attr', 0):08X}_{h.get('code', 0):08X}"))
    return events


def snapshot(ip: str, code: str) -> bytes | None:
    """One JPEG frame from the printer camera, or None if it can't be had quickly."""
    cmd = ["ffmpeg", "-loglevel", "error", "-rtsp_transport", "tcp",
           "-i", f"rtsps://bblp:{code}@{ip}:322/streaming/live/1",
           "-frames:v", "1", "-vf", "scale=960:-1", "-f", "image2pipe", "-c:v", "mjpeg", "-"]
    try:
        out = subprocess.run(cmd, capture_output=True, timeout=20).stdout
    except (OSError, subprocess.TimeoutExpired):  # never log the command: it holds the access code
        return None
    return out or None


class Notifier:
    def __init__(self, camera=None):
        self.camera = camera

    def send(self, title: str, body: str) -> None:
        if config.NTFY_URL:
            image = self.camera() if self.camera and config.NTFY_SNAPSHOT else None
            try:
                if image:
                    # With an attachment the message travels as query parameters.
                    httpx.put(config.NTFY_URL, content=image, timeout=20,
                              params={"title": title, "message": body, "filename": "printer.jpg"}).raise_for_status()
                else:
                    httpx.post(config.NTFY_URL, content=body.encode(), headers={"Title": title}, timeout=10).raise_for_status()
            except httpx.HTTPError:
                if image:  # e.g. the server has attachments turned off
                    try:
                        httpx.post(config.NTFY_URL, content=body.encode(), headers={"Title": title}, timeout=10).raise_for_status()
                    except httpx.HTTPError:
                        operations.event("ntfy", "Delivery failed", False)
                        log.warning("ntfy delivery failed")
                    else: operations.event("ntfy", "Delivery sent")
                else:
                    operations.event("ntfy", "Delivery failed", False)
                    log.warning("ntfy delivery failed")
            else: operations.event("ntfy", "Delivery sent")
        if config.HA_WEBHOOK_URL:
            try:
                httpx.post(config.HA_WEBHOOK_URL, json={"title": title, "message": body}, timeout=10).raise_for_status()
            except httpx.HTTPError:
                operations.event("home_assistant", "Webhook failed", False)
                log.warning("Home Assistant webhook failed")
            else: operations.event("home_assistant", "Webhook sent")


SENSORS = {
    "gcode_state": ("State", None, None),
    "mc_percent": ("Progress", "%", None),
    "mc_remaining_time": ("Time remaining", "min", "duration"),
    "nozzle_temper": ("Nozzle temperature", "°C", "temperature"),
    "bed_temper": ("Bed temperature", "°C", "temperature"),
    "chamber_temper": ("Chamber temperature", "°C", "temperature"),
}


def discovery_messages(serial: str) -> list[tuple[str, str]]:
    """Home Assistant MQTT-discovery configs, one sensor per metric."""
    out = []
    for key, (name, unit, dclass) in SENSORS.items():
        cfg = {
            "name": f"Bambu {name}", "unique_id": f"lantern_{serial}_{key}",
            "state_topic": f"lantern/{serial}/state", "value_template": f"{{{{ value_json.{key} }}}}",
            "device": {"identifiers": [f"lantern_{serial}"], "name": "Bambu X1C (LANtern)", "manufacturer": "Bambu Lab"},
        }
        if unit:
            cfg["unit_of_measurement"] = unit
        if dclass:
            cfg["device_class"] = dclass
        out.append((f"homeassistant/sensor/lantern_{serial}_{key}/config", json.dumps(cfg)))
    return out


class Monitor:
    def __init__(self, ip: str, serial: str, code: str, notifier: Notifier | None = None, name: str = "", push: bool = True):
        self.ip, self.serial, self.code = ip, serial, code
        self.name, self.push = name, push
        self.notifier = notifier or Notifier(lambda: snapshot(ip, code))
        self.pusher = apns.LiveActivityPusher(serial=serial, name=name)
        self.state: dict = {}
        self.received = None
        self.run = 0
        self.captured = set()
        self.ha: mqtt.Client | None = None
        self.client: mqtt.Client | None = None
        self.connected = False
        self.error = ""

    def start(self) -> None:
        MONITORS[self.serial] = self
        threading.Thread(target=self._run, daemon=True).start()

    def _run(self) -> None:
        delay = 2
        while True:
            try:
                der = ssl.PEM_cert_to_DER_cert(ssl.get_server_certificate((self.ip, 8883), timeout=5))
                printer_ftp._check_pin(self.ip, der)
                break
            except printer_ftp.CertificateChanged as e:
                self.error = str(e); log.error("monitor certificate mismatch: %s", type(e).__name__); return
            except ValueError:
                self.error = "Printer pin storage is corrupt"; log.error("monitor pin storage is corrupt"); return
            except (OSError, ssl.SSLError) as e:
                self.error = "Printer certificate connection unavailable"; log.warning("monitor retry in %s seconds: %s", delay, type(e).__name__)
                time.sleep(delay); delay = min(delay * 2, 60)
        if config.HA_MQTT_HOST:
            self.ha = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id=f"lantern-ha-{self.serial}")
            if config.HA_MQTT_USER:
                self.ha.username_pw_set(config.HA_MQTT_USER, config.HA_MQTT_PASSWORD)
            self.ha.connect_async(config.HA_MQTT_HOST, config.HA_MQTT_PORT)
            self.ha.loop_start()
            for topic, payload in discovery_messages(self.serial):
                self.ha.publish(topic, payload, retain=True)
        c = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id=f"lantern-monitor-{self.serial}")
        c.username_pw_set("bblp", self.code)
        c.tls_set(cert_reqs=ssl.CERT_NONE)
        c.tls_insecure_set(True)
        c.on_connect = self._on_connect
        c.on_message = self._on_message
        c.on_disconnect = self._on_disconnect
        c.reconnect_delay_set(2, 60)
        c.connect_async(self.ip, 8883, keepalive=30)
        self.client = c
        c.loop_forever(retry_first_connection=True)

    def _on_connect(self, client, userdata, flags, rc, props=None):
        self.connected = getattr(rc, "value", rc) == 0
        operations.event("monitor:"+self.serial, "Connected" if self.connected else "Connection refused", self.connected)
        self.error = "" if self.connected else "MQTT connection refused"
        if not self.connected: return
        client.subscribe(f"device/{self.serial}/report")
        client.publish(f"device/{self.serial}/request",
                       json.dumps({"pushing": {"sequence_id": "0", "command": "pushall"}}))

    def _on_disconnect(self, client, userdata, flags, rc, props=None):
        self.connected = False
        operations.event("monitor:"+self.serial, "Disconnected", False)
        self.error = "MQTT disconnected"

    def _on_message(self, client, userdata, msg):
        try:
            report = json.loads(msg.payload)
        except ValueError:
            return
        self.handle(report)

    def _notify(self, events: list[tuple[str, str]]) -> None:
        for title, body in events:
            self.notifier.send(f"{title} · {self.name}" if self.name else title, body)

    def handle(self, report: dict) -> None:
        old = dict(self.state)
        merge_report(self.state, report)
        if config.JOURNAL_CAPTURE and self.state.get("subtask_name"):
            old_state, new_state = old.get("gcode_state"), self.state.get("gcode_state")
            job = self.state["subtask_name"]
            if new_state in {"PREPARE", "RUNNING"} and (old_state not in {"PREPARE", "RUNNING", "PAUSE"} or not self.run):
                self.run = int(time.time() * 1000); self.captured.clear()
            if new_state in {"PREPARE", "RUNNING"} and not self.run: self.run = int(time.time() * 1000)
            if self.run:
                stages = []
                if new_state in {"PREPARE", "RUNNING"} and old_state not in {"PREPARE", "RUNNING", "PAUSE"}: stages.append("Start")
                if new_state == "RUNNING" and old.get("layer_num") != self.state.get("layer_num") and self.state.get("layer_num") == 1: stages.append("First layer")
                if new_state in {"FINISH", "FAILED"} and old_state != new_state: stages.append("Finished" if new_state == "FINISH" else "Failed")
                for stage in stages:
                    if stage in self.captured: continue
                    self.captured.add(stage)
                    threading.Thread(target=self._capture, args=(job, self.run, stage), daemon=True).start()
        if isinstance(report.get("print"), dict) and any(k in report["print"] for k in ("gcode_state", "mc_percent", "subtask_name", "stg_cur")):
            self.received = time.time()
        events = detect_events(old, self.state)
        if events:  # a snapshot takes seconds, so don't hold up the MQTT thread
            threading.Thread(target=self._notify, args=(events,), daemon=True).start()
        if self.push: self.pusher.handle(self.state)
        if self.ha:
            self.ha.publish(f"lantern/{self.serial}/state", json.dumps(self.state))

    def _capture(self, job: str, run: int, stage: str) -> None:
        for attempt in range(2):
            try:
                data = snapshot(self.ip, self.code)
                if data:
                    journal.save(self.serial, job, run, stage, data); return
            except OSError:
                log.warning("Camera journal capture failed for %s", self.serial)
            if attempt == 0: time.sleep(2)
        log.warning("Camera journal capture unavailable for %s (%s)", self.serial, stage)
