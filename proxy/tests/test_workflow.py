import io
import json
import struct
import zipfile
import xml.etree.ElementTree as ET
import pytest

from fastapi.testclient import TestClient

from app import config, jobs, mesh, printer_ftp, profiles, slicer, threemf
from app.main import app


def stl():
    data = bytearray(80 + 4 + 50)
    struct.pack_into("<I", data, 80, 1)
    struct.pack_into("<12fH", data, 84, 0, 0, 1, 0, 0, 0, 20, 0, 0, 0, 20, 0, 0)
    return bytes(data)


def gcode(path, plate=1, settings="", end=""):
    with zipfile.ZipFile(path, "w") as z:
        z.writestr(f"Metadata/plate_{plate}.gcode", f"; HEADER_BLOCK_START\n{settings}\n; EXECUTABLE_BLOCK_START\nG28\n; start printing object\nG1 X1\n; END_PRINT\n{end}\n")


def test_stl_paint_geometry_and_api(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    objects = mesh.objects(stl(), "cube.stl")
    assert len(objects) == 1 and len(objects[0]["triangles"]) > 1
    assert all(len(t["v"]) == 3 for t in objects[0]["triangles"])
    output = mesh.paint(stl(), "cube.stl", {"1": {"0": 2, "1": 3}})
    with zipfile.ZipFile(io.BytesIO(output)) as z:
        root = ET.fromstring(z.read(mesh.MODEL))
        assert root.find(".//{*}metadata").text.startswith("BambuStudio")
        triangles = root.findall(".//{*}triangle")
        assert [t.get("paint_color") for t in triangles[:2]] == ["8", "0C"]
        assert len(triangles) == len(objects[0]["triangles"])
    client = TestClient(app)
    r = client.post("/api/models/mesh", files={"file": ("cube.stl", stl())})
    assert r.status_code == 200 and r.json()["objects"][0]["id"] == 1
    r = client.post("/api/models/paint", files={"file": ("cube.stl", stl())}, data={"colors": '{"1":{"0":2}}'})
    assert r.status_code == 200 and r.content.startswith(b"PK")
    assert client.post("/api/models/paint", files={"file": ("cube.stl", stl())}, data={"colors": '{"1":{"0":9}}'}).status_code == 422


def test_existing_3mf_paint_preserves_other_objects(tmp_path):
    src = tmp_path / "input.3mf"
    with zipfile.ZipFile(src, "w") as z:
        z.writestr(mesh.MODEL, '<model xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02"><resources><object id="1"><mesh><vertices><vertex x="0" y="0" z="0"/><vertex x="1" y="0" z="0"/><vertex x="0" y="1" z="0"/></vertices><triangles><triangle v1="0" v2="1" v3="2" pid="9"/></triangles></mesh></object><object id="2"><mesh><vertices><vertex x="0" y="0" z="0"/><vertex x="1" y="0" z="0"/><vertex x="0" y="1" z="0"/></vertices><triangles><triangle v1="0" v2="1" v3="2"/></triangles></mesh></object></resources></model>')
        z.writestr("other.txt", "preserved")
    output = mesh.paint(src.read_bytes(), src.name, {"1": {"0": 2}})
    with zipfile.ZipFile(io.BytesIO(output)) as z:
        assert z.read("other.txt") == b"preserved"
        root = ET.fromstring(z.read(mesh.MODEL))
        objects = root.findall(".//{*}object")
        assert objects[0].find(".//{*}triangle").get("pid") == "9"
        assert objects[0].find(".//{*}triangle").get("paint_color") == "8"
        assert objects[1].find(".//{*}triangle").get("paint_color") is None
    assert len(mesh.objects(src.read_bytes(), src.name)) == 2


def test_compare_sliced_settings_and_gcode(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    a, b = tmp_path / "a.3mf", tmp_path / "b.3mf"
    gcode(a, settings="; filament_type = PLA\n; retraction_length = 0.8\n; wipe = 1", end="G1 E-2")
    gcode(b, plate=2, settings="; filament_type = PETG\n; retraction_length = 1.2\n; wipe = 0", end="G1 E-4")
    out = threemf.compare(a, b, 1, 2)
    assert out["left_plate"] == 1 and out["right_plate"] == 2
    values = {v["key"]: v for v in out["values"]}
    assert values["retraction_length"]["left"] == "0.8" and values["retraction_length"]["right"] == "1.2"
    assert "G1 E-2" in out["end_diff"] and "G1 E-4" in out["end_diff"]
    assert any("Retraction length: 0.8" in item for item in out["diagnostics"])
    assert threemf.machine_settings(a)["nozzle_diameter"] == ""
    client = TestClient(app)
    r = client.post("/api/models/compare", files={"left": ("a.3mf", a.read_bytes()), "right": ("b.3mf", b.read_bytes())},
                    params={"left_plate": 1, "right_plate": 2})
    assert r.status_code == 200 and r.json()["right_plate"] == 2


def test_journal_capture_retention_and_telemetry(tmp_path, monkeypatch):
    from app import journal, monitor
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    monkeypatch.setattr(config, "JOURNAL_CAPTURE", True)
    monkeypatch.setattr(config, "printer_configs", lambda: [{"serial": "ABC", "ip": "127.0.0.1", "code": "x"}])
    monkeypatch.setattr(monitor, "MONITORS", {})
    monkeypatch.setattr(monitor, "snapshot", lambda ip, code: b"\xff\xd8frame")
    watcher = monitor.Monitor("127.0.0.1", "ABC", "x", push=False)
    watcher.start = lambda: None
    monitor.MONITORS["ABC"] = watcher
    watcher.handle({"print": {"gcode_state": "RUNNING", "subtask_name": "Cube", "mc_percent": 5, "layer_num": 1}})
    import time
    for _ in range(100):
        if journal.latest("ABC", "Cube"): break
        time.sleep(.01)
    assert journal.latest("ABC", "Cube")
    for n in range(12): journal.save("ABC", "Cube", n, "Finished", b"\xff\xd8frame")
    assert len(list(journal.folder("ABC", "Cube").iterdir())) <= 10
    client = TestClient(app)
    assert client.get("/api/printer/telemetry", params={"serial": "ABC"}).json()["state"] == "RUNNING"
    assert client.get("/api/printer/journal", params={"serial": "BAD", "job": "Cube"}).status_code == 404
    assert client.get("/api/camera/snapshot", params={"ip": "127.0.0.1", "code": "x"}).content == b"\xff\xd8frame"


def test_job_manifest_survives_restart_and_interruption(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    job = jobs.create("Cube", ["PLA"]); job.plate = 2; job.summary = {"prediction": 30}
    job.state = "done"; job.result = job.dir / "result.gcode.3mf"; job.result.write_bytes(b"result")
    jobs.persist(job); jobs.JOBS.pop(job.id)
    recovered = jobs.restore(job.id)
    assert recovered.title == "Cube" and recovered.plate == 2 and recovered.summary["prediction"] == 30
    job.state = "slicing"; jobs.persist(job)
    assert jobs.restore(job.id).state == "failed"
    assert "restarted" in jobs.restore(job.id).error


def test_auth_and_printer_targets_are_guarded(monkeypatch):
    monkeypatch.setattr(config, "ALLOW_UNAUTHENTICATED", False)
    monkeypatch.setattr(config, "API_TOKEN", "")
    client = TestClient(app)
    assert client.get("/api/profiles").status_code == 401
    monkeypatch.setattr(config, "API_TOKEN", "test-token")
    assert client.get("/api/profiles", headers={"Authorization": "Bearer test-token"}).status_code == 200
    assert client.get("/api/camera/snapshot", params={"ip": "169.254.169.254", "code": "x"}, headers={"Authorization": "Bearer test-token"}).status_code == 422


def test_archive_expansion_is_bounded(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "MAX_ZIP_BYTES", 5)
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w") as z: z.writestr("cube.stl", b"123456")
    with pytest.raises(Exception) as e:
        from app.main import _archive_limit
        _archive_limit(data.getvalue())
    assert e.value.status_code == 413


def test_readiness_reports_missing_slicer(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "ORCA_BIN", str(tmp_path / "missing"))
    monkeypatch.setattr(config, "ORCA_PROFILES", tmp_path)
    response = TestClient(app).get("/ready")
    assert response.status_code == 200
    assert response.json()["ok"] is False and response.json()["profiles"] is True


def test_monitor_accepts_paho_v2_reason_code(monkeypatch):
    from app import monitor
    from paho.mqtt.reasoncodes import ReasonCode
    from paho.mqtt.packettypes import PacketTypes
    watcher = monitor.Monitor("127.0.0.1", "ABC", "x", push=False)
    class Client:
        def __init__(self): self.calls = []
        def subscribe(self, topic): self.calls.append(topic)
        def publish(self, topic, payload): self.calls.append(topic)
    client = Client()
    watcher._on_connect(client, None, None, ReasonCode(PacketTypes.CONNACK, "Success"))
    assert watcher.connected and len(client.calls) == 2
    monkeypatch.setattr(monitor, "MONITORS", {"ABC": watcher})
    assert TestClient(app).get("/api/diagnostics").json()["monitor_connected"] is True
    watcher._on_connect(client, None, None, ReasonCode(PacketTypes.CONNACK, "Not authorized"))
    assert not watcher.connected and len(client.calls) == 2


def test_mesh_validation_and_repair(tmp_path):
    data = bytearray(84 + 50 * 2); struct.pack_into("<I", data, 80, 2)
    struct.pack_into("<12fH", data, 84, 0,0,0, 0,0,0, 1,0,0, 0,1,0, 0)
    struct.pack_into("<12fH", data, 134, 0,0,0, 0,0,0, 0,0,0, 0,0,0, 0)
    result = mesh.validate(bytes(data), "m.stl")
    assert any(i["code"] == "degenerate" for i in result["issues"])
    assert result["repairable"]
    repaired = mesh.repair(bytes(data), "m.stl")
    assert struct.unpack_from("<I", repaired, 80)[0] == 1


def test_custom_filament_validation_and_hms_steps(monkeypatch):
    from app import hms
    monkeypatch.setattr(profiles, "resolve", lambda kind,name: {"filament_type":["PLA"],"name":"base"})
    result = profiles.custom({"name":"My PLA","inherits":"base","nozzle_temperature":[220]})
    assert result["name"] == "My PLA" and result["filament_type"] == ["PLA"]
    with pytest.raises(ValueError): profiles.custom({"name":"bad"})
    async def table(): return {}
    monkeypatch.setattr(hms, "_table", table)
    import asyncio
    assert asyncio.run(hms.lookup(1,2))["steps"]


def test_admin_requires_separate_token_and_never_exposes_secrets(monkeypatch):
    from app import admin
    monkeypatch.setenv("LANTERN_ADMIN_TOKEN", "admin-secret")
    monkeypatch.setattr(config, "API_TOKEN", "phone-secret")
    client = TestClient(app)
    assert client.get("/admin/api").status_code == 401
    assert client.post("/admin/login", json={"token": "phone-secret"}).status_code == 401
    assert client.post("/admin/login", json={"token": "admin-secret"}).status_code == 200
    response = client.get("/admin/api")
    assert response.status_code == 200
    assert "admin-secret" not in response.text and "phone-secret" not in response.text
    assert "service" in response.json() and "jobs" in response.json()
    assert client.post("/admin/logout").status_code == 200
    assert client.get("/admin/api").status_code == 401


def test_admin_settings_mask_secrets_and_cleanup_preserves_active(tmp_path, monkeypatch):
    from app import operations
    monkeypatch.setenv("LANTERN_ADMIN_TOKEN","admin")
    monkeypatch.setenv("LANTERN_ENV_FILE",str(tmp_path/"admin.env"))
    monkeypatch.setattr(config,"DATA_DIR",tmp_path)
    monkeypatch.setattr(operations,"_events",[])
    monkeypatch.setattr(jobs,"JOBS",{})
    client=TestClient(app); client.post("/admin/login",json={"token":"admin"})
    assert client.post("/admin/settings",json={"SLICER_CONCURRENCY":"3","THINGIVERSE_TOKEN":"secret"}).status_code==200
    settings=client.get("/admin/settings").json()
    assert settings["values"]["THINGIVERSE_TOKEN"]["configured"] and settings["values"]["THINGIVERSE_TOKEN"]["value"]==""
    assert client.post("/admin/settings",json={"SLICER_CONCURRENCY":"99"}).status_code==422
    assert client.post("/admin/cleanup",json={"scope":"bad"}).status_code==422
    failed=jobs.Job("123456abcdef",state="failed"); jobs.persist(failed); jobs.JOBS[failed.id]=failed
    interrupted=jobs.Job("234567abcdef",state="slicing"); jobs.persist(interrupted)
    active=jobs.Job("345678abcdef",state="slicing"); jobs.persist(active); jobs.JOBS[active.id]=active
    assert client.post("/admin/cleanup",json={"scope":"failed"}).json()["removed"]==1
    assert not failed.dir.exists() and interrupted.dir.exists() and active.dir.exists() and active.id in jobs.JOBS
    assert (tmp_path/"admin.env").stat().st_mode & 0o777 == 0o600
    operations.event("ntfy","Delivery failed",False)
    assert client.get("/admin/api").json()["delivery"]["ntfy"]["success"] is False
    assert operations.events()[0]["kind"]=="ntfy"
    assert (tmp_path/"admin-events.json").exists()
    monkeypatch.setattr(operations,"_events",[])
    assert operations.events()[0]["kind"]=="ntfy"
    assert client.post("/admin/settings",json={"THINGIVERSE_TOKEN":""}).status_code==200
    assert operations.read()["THINGIVERSE_TOKEN"]=="secret"
    assert client.post("/admin/settings",json={"SLICER_CONCURRENCY":"4"},headers={"Origin":"https://wrong.example"}).status_code==403
    assert client.post("/admin/cleanup",json={"scope":"failed"}).json()["removed"]==0


def test_admin_configuration_preserves_unrelated_entries(tmp_path, monkeypatch):
    from app import operations
    env = tmp_path / "admin.env"
    env.write_text("# retain\nUNRELATED=keep\nCULTS3D_USER='old user'\n")
    monkeypatch.setenv("LANTERN_ENV_FILE",str(env))
    monkeypatch.setattr(config,"DATA_DIR",tmp_path)
    monkeypatch.setattr(operations,"_events",[])
    monkeypatch.setattr(config,"CULTS_USER",config.CULTS_USER)
    monkeypatch.setattr(config,"NTFY_URL",config.NTFY_URL)
    operations.save({"CULTS3D_USER":"new user","NTFY_URL":"https://example.test/#private"})
    assert "# retain\nUNRELATED=keep\n" in env.read_text()
    assert operations.read()["CULTS3D_USER"]=="new user"
    assert operations.read()["NTFY_URL"]=="https://example.test/#private"
    config.apply_overrides()
    assert config.CULTS_USER=="new user"


def test_color_cache_changes_and_cli_flags(tmp_path, monkeypatch):
    src = tmp_path / "a.stl"; src.write_bytes(stl())
    key = jobs.cache_key(src, "M", "P", ["A", "A"], {}, colors=["#FFFFFF", "#FF0000"])
    assert key != jobs.cache_key(src, "M", "P", ["A", "A"], {}, colors=["#FFFFFF", "#0000FF"])
    assert jobs.cache_key(src, "M", "P", ["A", "A"], {}) != key
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    import asyncio
    calls = []
    class Proc:
        returncode = 0
        async def communicate(self): return b"", b""
    async def exec_(*args, **kw):
        calls.append(args)
        (tmp_path / "result.gcode.3mf").write_bytes(b"")
        return Proc()
    monkeypatch.setattr(slicer.profiles, "write_flat", lambda kind, name, dest, *a: dest)
    monkeypatch.setattr(slicer.asyncio, "create_subprocess_exec", exec_)
    asyncio.run(slicer.slice_model(src, tmp_path, "M", "P", ["A", "A"], colors=["#FFFFFF", "#FF0000"]))
    assert "--filament-colour" in calls[0] and "#FFFFFF;#FF0000" in calls[0]


def test_toolpath_layers_travel_and_extrusion(tmp_path):
    p = tmp_path / "tool.3mf"
    with zipfile.ZipFile(p, "w") as z:
        z.writestr("Metadata/plate_1.gcode", ";LAYER_CHANGE\n;Z:0.2\nG90\nM82\nG1 X1 Y1\nG1 X2 Y2 E1\n;LAYER_CHANGE\n;Z:0.4\nG1 X3 Y3\n")
    a = threemf.toolpath(p, 1, 0)
    b = threemf.toolpath(p, 1, 1)
    assert a["layers"] == 2 and a["heights"] == [0.2, 0.4]
    assert a["segments"][-1][5] == "other" and b["segments"][-1][5] == "travel"


def test_printer_config_and_machine_profile(monkeypatch):
    monkeypatch.setattr(config, "PRINTER_IP", "1")
    monkeypatch.setattr(config, "PRINTER_SERIAL", "A")
    monkeypatch.setattr(config, "PRINTER_CODE", "x")
    monkeypatch.setenv("PRINTERS_JSON", '[{"ip":"2","serial":"B","code":"y"},{"ip":"1","serial":"A","code":"x"}]')
    assert [p["serial"] for p in config.printer_configs()] == ["A", "B"]
    monkeypatch.setattr(profiles, "_index", lambda: {("process", "0.20mm Standard @BBL P1P"): None,
                                                   ("filament", "Bambu PLA Basic @BBL P1S 0.4 nozzle"): None})
    assert profiles.machine_process("Bambu Lab P1S 0.4 nozzle", config.DEFAULT_PROCESS) == "0.20mm Standard @BBL P1P"
    assert profiles.machine_filament("Bambu Lab P1S 0.4 nozzle", "Bambu PLA Basic @BBL X1C") == "Bambu PLA Basic @BBL P1S 0.4 nozzle"


def test_printer_paths_and_manage(tmp_path, monkeypatch):
    assert printer_ftp.safe_path("/timelapse/a.mp4") == "/timelapse/a.mp4"
    for bad in ("../a", "/a/../b", "/a\nb"):
        with pytest.raises(ValueError): printer_ftp.safe_path(bad)
    calls = []
    class FTP:
        def mkd(self, p): calls.append(("mkdir", p))
        def rename(self, a, b): calls.append(("rename", a, b))
        def delete(self, p): calls.append(("delete", p))
        def quit(self): pass
    monkeypatch.setattr(printer_ftp, "_open", lambda *_: FTP())
    printer_ftp.manage("x", "y", "mkdir", "/", "new")
    printer_ftp.manage("x", "y", "rename", "/old.3mf", "new.3mf")
    printer_ftp.manage("x", "y", "delete", "/new.3mf")
    assert calls == [("mkdir", "/new"), ("rename", "/old.3mf", "/new.3mf"), ("delete", "/new.3mf")]
    with pytest.raises(ValueError): printer_ftp.manage("x", "y", "delete", "/")


def test_transform_geometry_and_advanced_options():
    source = stl()
    transformed = mesh.transform(source, "a.stl", {"1": {"x": 10, "scale": 2}})
    with zipfile.ZipFile(io.BytesIO(transformed)) as z:
        root = ET.fromstring(z.read(mesh.MODEL))
        assert float(root.findall(".//{*}vertex")[0].get("x")) == 10
    assert slicer.advanced_overrides({"wall_loops": 3, "infill_pattern": "gyroid"}) == {"wall_loops": "3", "infill_pattern": "gyroid"}
    with pytest.raises(ValueError): slicer.advanced_overrides({"wall_loops": 100})
    with pytest.raises(ValueError): slicer.advanced_overrides({"bad": "1"})


def test_project_plate_operations(tmp_path):
    source = stl()
    data = mesh.project(source, "model.stl", "add", plate=2, name="Second")
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        assert z.namelist().count("Metadata/model_settings.config") == 1
        root = ET.fromstring(z.read("Metadata/model_settings.config"))
        assert len(root.findall("plate")) == 2
    data = mesh.project(data, "model.3mf", "rename", plate=2, name="Renamed")
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        root = ET.fromstring(z.read("Metadata/model_settings.config"))
        assert any(m.get("value") == "Renamed" for m in root.findall(".//metadata"))
    data = mesh.project(data, "model.3mf", "move", plate=2, source=1, object_id=1)
    data = mesh.project(data, "model.3mf", "delete", plate=1)
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        assert len(ET.fromstring(z.read("Metadata/model_settings.config")).findall("plate")) == 1


def test_support_paint_preserves_color():
    source = mesh.paint(stl(), "a.stl", {"1": {"0": 2}})
    output = mesh.paint(source, "a.3mf", {"1": {"0": 2}}, support=True)
    with zipfile.ZipFile(io.BytesIO(output)) as z:
        t = ET.fromstring(z.read(mesh.MODEL)).findall(".//{*}triangle")[0]
        assert t.get("paint_color") == "8" and t.get("paint_supports") == "8"
