import zipfile
import asyncio
from unittest.mock import Mock, call

import pytest

from app import config, jobs, printer_ftp


def test_filament_info(tmp_path):
    p = tmp_path / "a.gcode.3mf"
    with zipfile.ZipFile(p, "w") as z:
        z.writestr(
            "Metadata/slice_info.config",
            '<config><plate><filament id="1" type="PLA" color="#FF0000" used_g="3.5"/>'
            '<filament id="2" type="PETG" color="#00FF00" used_g="1.0"/></plate></config>',
        )
    info = jobs.filament_info(p)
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
