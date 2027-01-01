import io
import asyncio
import json
import zipfile

from fastapi.testclient import TestClient

from app import config, hms, jobs, monitor, slicer, threemf
from app.main import app

client = TestClient(app)


def test_process_overrides():
    assert slicer.process_overrides(0.12, 150, True, 4, "Cool Plate") == {
        "curr_bed_type": "Cool Plate",
        "layer_height": "0.12", "sparse_infill_density": "100%", "enable_support": "1", "wall_loops": "4"}
    assert slicer.process_overrides() == {"curr_bed_type": "Textured PEI Plate"}
    assert slicer.process_overrides(supports=False)["enable_support"] == "0"


def test_detect_events_and_merge():
    s = monitor.merge_report({}, {"print": {"gcode_state": "RUNNING", "subtask_name": "benchy", "hms": []}})
    old = dict(s)
    monitor.merge_report(s, {"print": {"gcode_state": "FINISH"}})
    assert monitor.detect_events(old, s) == [("Print finished", "benchy")]
    # first snapshot must not notify, a new HMS entry must
    assert monitor.detect_events({}, s) == []
    old = dict(s)
    monitor.merge_report(s, {"print": {"hms": [{"attr": 0x0C000300, "code": 0x00020001}]}})
    assert monitor.detect_events(old, s)[0][0] == "Printer alert"


def test_ha_discovery_has_sensor_per_metric():
    msgs = monitor.discovery_messages("SN1")
    assert len(msgs) == len(monitor.SENSORS)
    cfg = json.loads(dict(msgs)["homeassistant/sensor/lantern_SN1_mc_percent/config"])
    assert cfg["state_topic"] == "lantern/SN1/state" and cfg["unit_of_measurement"] == "%"


def test_notifier_posts_to_ntfy_and_webhook(monkeypatch):
    calls = []
    class Reply:
        def raise_for_status(self): pass
    monkeypatch.setattr(config, "NTFY_URL", "http://ntfy/x")
    monkeypatch.setattr(config, "HA_WEBHOOK_URL", "http://ha/hook")
    monkeypatch.setattr(monitor.httpx, "post", lambda url, **kw: calls.append((url, kw)) or Reply())
    monitor.Notifier().send("T", "B")
    assert [c[0] for c in calls] == ["http://ntfy/x", "http://ha/hook"]
    assert calls[0][1]["headers"]["Title"] == "T"


def test_hms_lookup_and_fallback(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    (tmp_path / "hms_en.json").write_text(json.dumps({"0C00030000020001": "Nozzle clogged"}))
    r = asyncio.run(hms.lookup(0x0C000300, 0x00020001))
    assert r["message"] == "Nozzle clogged" and r["wiki"].endswith("0C00_0300_0002_0001")
    r = asyncio.run(hms.lookup(1, 2))
    assert "No description" in r["message"]


def test_plate_thumbnail(tmp_path):
    p = tmp_path / "a.3mf"
    with zipfile.ZipFile(p, "w") as z:
        z.writestr("Metadata/plate_1.png", b"PNG")
    assert threemf.plate_thumbnail(p) == b"PNG"


def test_slice_cache_reuses_result(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    calls = []

    async def fake_slice(model, outdir, machine, process, filaments, overrides=None, plate=1, arrange=False):
        calls.append(overrides)
        out = outdir / "result.gcode.3mf"
        with zipfile.ZipFile(out, "w") as z:
            z.writestr("Metadata/plate_1.gcode", "G1")
        return out

    monkeypatch.setattr(jobs.slicer, "slice_model", fake_slice)
    src = tmp_path / "m.stl"
    src.write_text("solid x\nendsolid x\n")

    def run(overrides):
        job = jobs.create("m", ["PLA"])
        asyncio.run(jobs.run(job, None, "", "", "m.stl", "M", "P", ["PLA"], overrides, src=src))
        return job

    first, second, third = run({"a": "1"}), run({"a": "1"}), run({"a": "2"})
    assert (first.state, first.cached) == ("done", False)
    assert second.cached is True and len(calls) == 2 and third.cached is False


def test_import_endpoint_slices_uploaded_file(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    seen = {}

    def fake_start(job, *args, **kwargs):
        seen.update(args=args, kwargs=kwargs)

    monkeypatch.setattr(jobs, "start", fake_start)
    r = client.post("/api/jobs/import", params={"filename": "benchy.stl", "infill": 20, "supports": "true",
                                               "filaments": "A,B"}, content=b"solid x")
    assert r.status_code == 200 and r.json()["title"] == "benchy"
    assert seen["args"][7] == {"curr_bed_type": "Textured PEI Plate", "sparse_infill_density": "20%", "enable_support": "1"}
    assert seen["kwargs"]["src"].read_bytes() == b"solid x"
    assert client.post("/api/jobs/import", params={"filename": "x.stl"}, content=b"").status_code == 413


def _zip(*names):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as z:
        for name in names:
            z.writestr(name, b"solid x")
    return buf.getvalue()


def test_import_zip_and_rejected_files(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    monkeypatch.setattr(config, "API_TOKEN", "")
    started = []
    monkeypatch.setattr(jobs, "start", lambda job, *a, **k: started.append(k["src"]))
    client = TestClient(app)

    def post(name, body, **params):
        return client.post("/api/jobs/import", params={"filename": name, **params}, content=body)

    many = _zip("a/part.stl", "b.3mf", "__MACOSX/a/._part.stl", "readme.txt")
    r = post("pack.zip", many)
    assert r.status_code == 409 and r.json()["detail"]["choose"] == ["a/part.stl", "b.3mf"]
    r = post("pack.zip", many, member="a/part.stl")
    assert r.status_code == 200 and r.json()["title"] == "part"
    assert post("pack.zip", _zip("../../evil.stl")).status_code == 200
    assert started[-1].parent.parent == tmp_path / "jobs" and started[-1].name == "evil.stl"
    assert post("pack.zip", many, member="readme.txt").status_code == 404
    assert post("pack.zip", _zip("readme.txt")).status_code == 415
    assert post("pack.zip", b"not a zip").status_code == 415
    assert post("page.html", b"<html>").status_code == 415


def test_safe_name_keeps_extension():
    assert jobs._safe("x" * 200 + ".stl").endswith("x.stl")
    assert jobs._safe("x" * 200 + ".gcode.3mf").endswith(".gcode.3mf")
    assert len(jobs._safe("x" * 200 + ".stl")) == 80


def test_monitor_reads_chamber_from_device_report():
    state = monitor.merge_report({}, {"print": {"device": {"ctc": {"info": {"temp": (60 << 16) | 27}}}}})
    assert state["chamber_temper"] == 27
    assert monitor.merge_report(state, {"print": {"device": {}}})["chamber_temper"] == 27
