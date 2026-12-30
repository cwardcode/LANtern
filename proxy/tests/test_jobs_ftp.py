import zipfile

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
