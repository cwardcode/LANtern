import json
import tarfile

import pytest
from fastapi.testclient import TestClient

from app import apns, backups, config, jobs, operations
from app.main import app


def login(monkeypatch):
    monkeypatch.setenv("LANTERN_ADMIN_TOKEN", "test-admin")
    client = TestClient(app)
    assert client.post("/admin/login", json={"token": "test-admin"}).status_code == 200
    return client


def test_profiles_and_job_provenance(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    monkeypatch.setattr(jobs, "JOBS", {})
    client = login(monkeypatch)
    assert set(client.get("/admin/profiles").json()) == {"machine", "process", "filament"}
    job = jobs.Job("123456abcdef", state="done", provenance={"machine": "X1C", "process": "0.2", "overrides": {"layer_height": "0.2"}})
    jobs.persist(job)
    response = client.get(f"/admin/jobs/{job.id}")
    assert response.json()["provenance"]["process"] == "0.2"
    assert client.get("/admin/jobs/invalid").status_code == 404


def test_safe_backup_preview_integrity_and_restore(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    monkeypatch.setattr(jobs, "JOBS", {})
    client = login(monkeypatch)
    job = jobs.Job("123456abcdef", state="done")
    jobs.persist(job)
    (job.dir / "result.gcode.3mf").write_bytes(b"sliced")
    (tmp_path / "apns.p8").write_text("private")
    (tmp_path / "printer_pins.json").write_text("private")
    (tmp_path / "admin.env").write_text("SECRET=private")
    assert client.post("/admin/backups").status_code == 200
    result = client.get("/admin/backups/preview").json()
    assert len(result["files"]) == 2
    assert all("private" not in x["name"] for x in result["files"])
    assert "apns.p8" in result["excluded"]
    (job.dir / "result.gcode.3mf").write_bytes(b"changed")
    assert client.post("/admin/backups/restore", json={}).status_code == 422
    assert client.post("/admin/backups/restore", json={"confirm": True}).json() == {"restored": 2}
    assert (job.dir / "result.gcode.3mf").read_bytes() == b"sliced"
    assert (tmp_path / "apns.p8").read_text() == "private"
    archive = tmp_path / "backups" / "lantern-backup.tar.gz"
    archive.write_bytes(b"broken")
    assert client.get("/admin/backups").json()["integrity"] is False
    assert client.get("/admin/backups/preview").status_code == 422


def test_push_diagnostics_track_tokens_without_exposing_them(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    monkeypatch.setattr(config, "APNS_KEY_ID", "")
    token = "ab" * 32
    apns.register("update", token, "A")
    apns._record("update", "invalidated", "A", token, "Apple rejected the device token")
    diagnostics = apns.diagnostics("A")
    assert diagnostics["tokens"]["update"] == 1
    assert diagnostics["kinds"]["update"]["invalidated_count"] == 1
    assert token not in json.dumps(diagnostics)
    assert len(diagnostics["kinds"]["update"]["fingerprint"]) == 12
    assert apns.payload("end", {"gcode_state": "FINISH", "subtask_name": "Cube"})["aps"]["alert"]["title"] == "Print finished"
    assert "alert" not in apns.payload("update", {"gcode_state": "PAUSE"})["aps"]
    assert apns.payload("update", {"gcode_state": "PAUSE", "notify": True})["aps"]["alert"]["title"] == "Print paused"


def test_backup_rejects_unsafe_member(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    backups.create()
    archive = tmp_path / "backups" / "lantern-backup.tar.gz"
    import io
    with tarfile.open(archive, "w:gz") as tar:
        data = json.dumps({"version": 1, "files": [{"name": "admin.env", "size": 1, "sha256": "x"}]}).encode()
        info = tarfile.TarInfo("backup-manifest.json"); info.size = len(data); tar.addfile(info, io.BytesIO(data))
        info = tarfile.TarInfo("admin.env"); info.size = 1; tar.addfile(info, io.BytesIO(b"x"))
    backups._status(backups._status() | {"sha256": backups._hash(archive)})
    with pytest.raises(ValueError, match="Unsafe"):
        backups.preview()
