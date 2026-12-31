from fastapi.testclient import TestClient

from app import apns, config, monitor
from app.main import app

client = TestClient(app)


def _enable(tmp_path, monkeypatch):
    key = tmp_path / "k.p8"
    key.write_text("x")
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    monkeypatch.setattr(config, "APNS_KEY_FILE", str(key))
    monkeypatch.setattr(config, "APNS_KEY_ID", "K")
    monkeypatch.setattr(config, "APNS_TEAM_ID", "T")


def test_register_validates_tokens(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    assert client.post("/api/push/register", json={"kind": "update", "token": "ab" * 32}).status_code == 200
    assert apns.tokens("update") == ["ab" * 32]
    assert client.post("/api/push/register", json={"kind": "update", "token": "../x"}).status_code == 422
    assert client.post("/api/push/register", json={"kind": "other", "token": "ab" * 32}).status_code == 422


def test_pusher_starts_updates_and_ends(tmp_path, monkeypatch):
    _enable(tmp_path, monkeypatch)
    now, sent = [1000.0], []
    pusher = apns.LiveActivityPusher(clock=lambda: now[0], submit=lambda *a: sent.append((a[0], a[1], a[3])))

    def step(state, percent, seconds):
        now[0] += seconds
        pusher.handle({"gcode_state": state, "mc_percent": percent})

    step("IDLE", 0, 0)
    step("RUNNING", 0, 1)
    step("RUNNING", 1, 5)   # throttled
    step("RUNNING", 2, 30)  # progress, plus the delayed remote start
    step("FINISH", 100, 5)
    assert sent == [("update", "update", 10), ("start", "start", 10), ("update", "update", 5), ("update", "end", 10)]


def test_payload_matches_app_content_state():
    aps = apns.payload("start", {"gcode_state": "RUNNING", "mc_percent": "5", "subtask_name": "Cube"}, now=10)["aps"]
    assert aps["content-state"] == {"percent": 5, "remainingMinutes": 0, "state": "RUNNING", "layer": 0, "totalLayers": 0}
    assert aps["attributes"] == {"jobName": "Cube"} and aps["attributes-type"] == "PrintActivityAttributes"


def test_snapshot_is_attached_to_ntfy(monkeypatch):
    calls = []

    class Reply:
        def raise_for_status(self):
            pass

    monkeypatch.setattr(config, "NTFY_URL", "https://ntfy.example/t")
    monkeypatch.setattr(config, "HA_WEBHOOK_URL", "")
    monkeypatch.setattr(monitor.httpx, "put", lambda url, **k: calls.append(k) or Reply())
    monitor.Notifier(lambda: b"jpeg").send("Print finished", "Cube")
    assert calls[0]["content"] == b"jpeg" and calls[0]["params"]["title"] == "Print finished"


def test_tokens_are_isolated_per_printer(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    a, b = "ab" * 32, "cd" * 32
    apns.register("update", a, "A")
    apns.register("update", b, "B")
    assert apns.tokens("update", "A") == [a]
    assert apns.tokens("update", "B") == [b]
    apns.forget("update", serial="A")
    assert apns.tokens("update", "A") == [] and apns.tokens("update", "B") == [b]
    assert apns.payload("start", {"printer_serial": "B", "printer_name": "Second"})["aps"]["attributes"]["printerSerial"] == "B"
