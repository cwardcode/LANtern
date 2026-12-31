import asyncio
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app import firmware, printer_ftp
from app.main import app


def test_official_url_and_version():
    url = firmware.KNOWN[firmware.LATEST]
    assert firmware.official_url(url)
    assert not firmware.official_url(url.replace("public-cdn.bblmw.com", "evil.example"))
    assert firmware.version("01.08.05.00") == (1, 8, 5, 0)
    assert firmware.version("invalid") is None
    assert firmware.filename(url.rsplit("/", 1)[-1])
    assert not firmware.filename("renamed.zip")


def test_staging_keeps_original_name(tmp_path, monkeypatch):
    from app import config
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    calls = []
    async def releases():
        return {"urls": firmware.KNOWN}
    async def download(url, dest):
        dest.write_bytes(b"PK\x03\x04firmware")
    monkeypatch.setattr(firmware, "releases", releases)
    monkeypatch.setattr(firmware, "download", download)
    monkeypatch.setattr(printer_ftp, "upload", lambda ip, code, local, remote: calls.append((ip, local.name, remote, local.read_bytes())))
    response = TestClient(app).post("/api/firmware/stage", params={"version": firmware.LATEST},
                                    json={"printer_ip": "printer", "access_code": "code"})
    assert response.status_code == 200
    assert calls[0][1] == calls[0][2] and calls[0][1].endswith(".zip")
    assert calls[0][3].startswith(b"PK")
