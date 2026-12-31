import io
import zipfile

from fastapi.testclient import TestClient

from app import config, threemf
from app.main import app

client = TestClient(app)


def _project(path):
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("Metadata/model_settings.config", """<config>
          <object id="1"><metadata key="name" value="Body"/></object>
          <object id="2"><metadata key="name" value="Lid"/></object>
          <plate><metadata key="plater_id" value="1"/><model_instance><metadata key="object_id" value="1"/></model_instance></plate>
          <plate><metadata key="plater_id" value="2"/><metadata key="plater_name" value="Lids"/>
            <model_instance><metadata key="object_id" value="2"/></model_instance></plate></config>""")
        z.writestr("Metadata/project_settings.config", '{"printer_model": "Bambu Lab A1 mini"}')
        z.writestr("Metadata/plate_2.png", b"png")


def _sliced(path):
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("Metadata/plate_2.gcode", "\n".join([
            "G1 X10 Y10 F30000", "; start printing object, unique label id: 300", "G1 X64 Y128 F30000",
            "G1 X128 Y128 E1 ; wall", "G1 E-.8", "G1 X250 Y250", "G1 X128 Y192", "G3 X64 Y128 I1 J1 E.5",
            "; stop printing object, unique label id: 300", "G1 X0 Y0 E1"]))
        z.writestr("Metadata/slice_info.config", """<config><plate><metadata key="index" value="2"/>
          <metadata key="prediction" value="614"/><metadata key="weight" value="0.58"/>
          <metadata key="outside" value="true"/><metadata key="label_object_enabled" value="true"/>
          <object identify_id="300" name="Lid" skipped="false"/>
          <filament id="1" type="PLA" color="#000000" used_g="0.58"/></plate></config>""")


def test_project_plates_and_printer(tmp_path):
    p = tmp_path / "m.3mf"
    _project(p)
    assert threemf.plates(p) == [{"index": 1, "name": "", "objects": ["Body"]},
                                 {"index": 2, "name": "Lids", "objects": ["Lid"]}]
    assert threemf.printer_model(p) == "Bambu Lab A1 mini"


def test_sliced_plate_summary_and_objects(tmp_path):
    p = tmp_path / "m.gcode.3mf"
    _sliced(p)
    assert threemf.gcode_plates(p) == [2]
    info = threemf.summary(p, 2)
    assert (info["prediction"], info["weight"], len(info["warnings"])) == (614, 0.58, 1)
    assert threemf.filament_info(p, 2)[0]["used_g"] == 0.58 and threemf.filament_info(p, 1) == []
    assert threemf.print_objects(p, 2) == [{"id": 300, "name": "Lid", "x": 0.25, "y": 0.25, "w": 0.25, "h": 0.25}]


def test_inspect_endpoint(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    p = tmp_path / "m.3mf"
    _project(p)
    r = client.post("/api/models/inspect", params={"filename": "m.3mf"}, content=p.read_bytes())
    assert r.status_code == 200
    plates = r.json()["plates"]
    assert [x["index"] for x in plates] == [1, 2] and plates[0]["thumbnail"] is None and plates[1]["thumbnail"]


def test_bed_warning_is_a_slicer_warning_not_live_temperature(tmp_path):
    p = tmp_path / "m.gcode.3mf"
    with zipfile.ZipFile(p, "w") as z:
        z.writestr("Metadata/slice_info.config", '<config><plate><metadata key="index" value="1"/><warning msg="bed_temperature_too_high_than_filament"/></plate></config>')
    warning = threemf.summary(p)["warnings"][0]
    assert "Slicer warning" in warning and "not the printer’s current temperature" in warning
