import zipfile
import asyncio
from unittest.mock import Mock, call

import pytest

from app import config, jobs, printer_ftp, threemf


def test_filament_info(tmp_path):
    p = tmp_path / "a.gcode.3mf"
    with zipfile.ZipFile(p, "w") as z:
        z.writestr(
            "Metadata/slice_info.config",
            '<config><plate><filament id="1" type="PLA" color="#FF0000" used_g="3.5"/>'
            '<filament id="2" type="PETG" color="#00FF00" used_g="1.0"/></plate></config>',
        )
    info = threemf.filament_info(p)
    assert [f["type"] for f in info] == ["PLA", "PETG"] and info[0]["color"] == "FF0000"


def test_pin_rejects_changed_cert(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    printer_ftp._check_pin("1.2.3.4", b"cert-a")
    printer_ftp._check_pin("1.2.3.4", b"cert-a")
    with pytest.raises(printer_ftp.CertificateChanged):
        printer_ftp._check_pin("1.2.3.4", b"cert-b")


def test_implicit_ftps_wraps_and_pins_before_greeting(monkeypatch):
    events = []
    raw = Mock()
    tls = Mock()
    tls.family = 2
    tls.getpeercert.return_value = b"certificate"
    context = Mock()
    context.wrap_socket.side_effect = lambda *a, **k: events.append("tls") or tls
    monkeypatch.setattr(printer_ftp.socket, "create_connection", lambda *a: raw)
    monkeypatch.setattr(printer_ftp, "_check_pin", lambda *a: events.append("pin"))
    ftp = printer_ftp._ImplicitFTPTLS(context=context)
    ftp.getresp = Mock(side_effect=lambda: events.append("greeting") or "220 ready")
    assert ftp.connect("printer", 990, timeout=30) == "220 ready"
    assert events == ["tls", "pin", "greeting"]
    context.wrap_socket.assert_called_once_with(raw, server_hostname="printer")
    assert tls.getpeercert.call_args == call(binary_form=True)
    ftp.close()


def test_implicit_ftps_closes_on_pin_error(monkeypatch):
    raw, tls, context = Mock(), Mock(), Mock()
    context.wrap_socket.return_value = tls
    monkeypatch.setattr(printer_ftp.socket, "create_connection", lambda *a: raw)
    def reject(*args):
        raise printer_ftp.CertificateChanged("changed")
    monkeypatch.setattr(printer_ftp, "_check_pin", reject)
    ftp = printer_ftp._ImplicitFTPTLS(context=context)
    with pytest.raises(printer_ftp.CertificateChanged):
        ftp.connect("printer", 990)
    tls.close.assert_called_once()
    raw.close.assert_called_once()


@pytest.mark.parametrize(
    "provider,url,headers,query_key",
    [
        ("thingiverse", "https://api.thingiverse.com/files/1/download", True, False),
        ("thingiverse", "https://cdn.example/file.stl", False, False),
        ("myminifactory", "https://www.myminifactory.com/api/v2/files/1/download", False, True),
        ("myminifactory", "https://cdn.example/file.stl?signature=x", False, False),
    ],
)
def test_download_credentials_stay_on_provider_hosts(tmp_path, monkeypatch, provider, url, headers, query_key):
    seen = []

    class Provider:
        async def download_url(self, *args):
            return url

    async def download(url, dest, supplied_headers):
        seen.append((url, supplied_headers))
        dest.write_bytes(b"fixture")

    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    monkeypatch.setattr(config, "THINGIVERSE_TOKEN", "test-token")
    monkeypatch.setattr(config, "MMF_KEY", "test-key")
    monkeypatch.setattr(jobs, "all_providers", lambda: {provider: Provider()})
    monkeypatch.setattr(jobs, "_download", download)
    job = jobs.create("test", ["PLA"])
    asyncio.run(jobs.run(job, provider, "1", "1", "file.gcode.3mf", "machine", "process", ["PLA"]))
    assert job.state == "done"
    requested_url, supplied_headers = seen[0]
    assert bool(supplied_headers) == headers
    assert ("key=test-key" in requested_url) == query_key


def test_listdir_parses_list_output(monkeypatch):
    ftp = Mock()
    lines = [
        "-rw-r--r--    1 1002     1002       163056 Dec 30 16:11 Outlet Wall Plate v2.gcode.3mf",
        "drwxr-xr-x    2 1002     1002        65536 Jan 02  2026 timelapse",
        "total 2",
    ]
    ftp.retrlines.side_effect = lambda cmd, cb: [cb(line) for line in lines]
    monkeypatch.setattr(printer_ftp, "_open", lambda *a: ftp)
    out = printer_ftp.listdir("printer", "code", "/")
    assert [(e["name"], e["is_dir"], e["size"]) for e in out] == [
        ("timelapse", True, 65536),
        ("Outlet Wall Plate v2.gcode.3mf", False, 163056),
    ]
    ftp.cwd.assert_called_once_with("/")
    ftp.mlsd.assert_not_called()


@pytest.mark.parametrize("output,status", [(b"--frame\r\n\xff\xd8x\xff\xd9", 200), (b"", 502)])
def test_camera_reports_ffmpeg_failure_without_leaking_code(monkeypatch, output, status):
    from fastapi.testclient import TestClient
    from app import main

    async def spawn(*cmd, **kwargs):
        stdout, stderr = asyncio.StreamReader(), asyncio.StreamReader()
        stdout.feed_data(output)
        stdout.feed_eof()
        stderr.feed_data(b"rtsps://bblp:SECRET99@printer: Connection refused\n")
        stderr.feed_eof()
        proc = Mock(stdout=stdout, stderr=stderr, returncode=1)

        async def wait():
            return 1

        proc.wait = wait
        return proc

    monkeypatch.setattr(config, "API_TOKEN", "")
    monkeypatch.setattr(main.asyncio, "create_subprocess_exec", spawn)
    r = TestClient(main.app).get("/api/camera/mjpeg", params={"ip": "printer", "code": "SECRET99"})
    assert r.status_code == status
    if status == 200:
        assert r.content == output
    else:
        assert "Connection refused" in r.json()["detail"] and "SECRET99" not in r.text


def test_failure_reason_names_cloudflare_challenge():
    from app import main

    error = RuntimeError("https://site/?key=secret")
    error.response = Mock(status_code=403, headers={"cf-mitigated": "challenge"})
    assert "Cloudflare" in main._failure_reason(error)
    assert main._failure_reason(RuntimeError("?key=secret")) == "RuntimeError"


def test_upload_goes_to_storage_root(tmp_path, monkeypatch):
    sent = []

    class FTP:
        def storbinary(self, cmd, f):
            sent.append(cmd)

        def quit(self):
            pass

    monkeypatch.setattr(printer_ftp, "_open", lambda ip, code: FTP())
    local = tmp_path / "a.3mf"
    local.write_bytes(b"x")
    printer_ftp.upload("ip", "code", local, "a.gcode.3mf")
    assert sent == ["STOR /a.gcode.3mf"]
