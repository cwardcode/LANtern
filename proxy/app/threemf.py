"""Read what Bambu/Orca 3MF files carry besides the model: plates, previews, estimates and objects."""
import io
import json
import re
import zipfile
import xml.etree.ElementTree as ET
from pathlib import Path



BED_MM = 256  # X1C
_MARKER = re.compile(r"; (start|stop) printing object, unique label id: (\d+)")

_WARNINGS = {"bed_temperature_too_high_than_filament":
             "The bed is warm for this filament; keep the door or lid open to avoid clogs."}


def _read(z: zipfile.ZipFile, name: str) -> bytes | None:
    try:
        return z.read(name)
    except KeyError:
        return None


def _config(z: zipfile.ZipFile, name: str) -> ET.Element | None:
    data = _read(z, name)
    try:
        return ET.fromstring(data) if data else None
    except ET.ParseError:
        return None


def _meta(element: ET.Element) -> dict[str, str]:
    return {m.get("key", ""): m.get("value", "") for m in element.findall("metadata")}


def gcode_plates(path: Path) -> list[int]:
    """Plate numbers that already have G-code."""
    try:
        with zipfile.ZipFile(path) as z:
            found = (re.fullmatch(r"Metadata/plate_(\d+)\.gcode", n) for n in z.namelist())
            return sorted(int(m.group(1)) for m in found if m)
    except zipfile.BadZipFile:
        return []


def image(path: Path, plate: int = 1) -> bytes | None:
    """The `plate_N.png` preview."""
    try:
        with zipfile.ZipFile(path) as z:
            return _read(z, f"Metadata/plate_{plate}.png")
    except zipfile.BadZipFile:
        return None


def plate_thumbnail(path: Path, plate: int = 1) -> bytes | None:
    """Return the plate preview PNG embedded in a Bambu/Orca 3MF, if any."""
    try:
        with zipfile.ZipFile(path) as z:
            for name in (f"Metadata/plate_{plate}.png", "Metadata/plate_1.png", "Metadata/thumbnail.png"):
                if name in z.namelist():
                    return z.read(name)
    except zipfile.BadZipFile:
        pass
    return None


def plates(path: Path) -> list[dict]:
    """Plates in a 3MF project with their names and object names. Empty for other formats."""
    try:
        with zipfile.ZipFile(path) as z:
            root = _config(z, "Metadata/model_settings.config")
    except zipfile.BadZipFile:
        return []
    if root is None:
        return [{"index": n, "name": "", "objects": []} for n in gcode_plates(path)]
    names = {o.get("id"): _meta(o).get("name", "") for o in root.findall("object")}
    out = []
    for plate in root.findall("plate"):
        meta = _meta(plate)
        if not meta.get("plater_id", "").isdigit():
            continue
        ids = [_meta(i).get("object_id") for i in plate.findall("model_instance")]
        out.append({"index": int(meta["plater_id"]), "name": meta.get("plater_name", ""),
                    "objects": [names.get(i) or f"Object {i}" for i in ids]})
    return sorted(out, key=lambda p: p["index"])


def printer_model(path: Path) -> str:
    """The printer a 3MF project was saved for, if it says."""
    try:
        with zipfile.ZipFile(path) as z:
            return json.loads(z.read("Metadata/project_settings.config")).get("printer_model", "")
    except (KeyError, ValueError, zipfile.BadZipFile, AttributeError):
        return ""


def _slice_plate(z: zipfile.ZipFile, plate: int) -> ET.Element | None:
    root = _config(z, "Metadata/slice_info.config")
    if root is None:
        return None
    return next((p for p in root.findall("plate") if _meta(p).get("index", str(plate)) == str(plate)), None)


def summary(path: Path, plate: int = 1) -> dict:
    """Estimated print time (seconds), filament weight and slicer warnings for a sliced plate."""
    out = {"prediction": 0, "weight": 0.0, "warnings": []}
    try:
        with zipfile.ZipFile(path) as z:
            element = _slice_plate(z, plate)
    except zipfile.BadZipFile:
        return out
    if element is None:
        return out
    meta = _meta(element)
    try:
        out["prediction"] = int(float(meta.get("prediction") or 0))
        out["weight"] = float(meta.get("weight") or 0)
    except ValueError:
        pass
    if meta.get("outside") == "true":
        out["warnings"].append("Part of the model is outside the printable area.")
    for warning in element.findall("warning"):
        message = warning.get("msg", "")
        out["warnings"].append(_WARNINGS.get(message) or message.replace("_", " ").capitalize())
    return out


def filament_info(path: Path, plate: int = 1) -> list[dict]:
    """Per-filament type/color/weight for one sliced plate."""
    try:
        with zipfile.ZipFile(path) as z:
            element = _slice_plate(z, plate)
    except zipfile.BadZipFile:
        return []
    if element is None:
        return []
    out = []
    for f in element.findall("filament"):
        try:
            out.append({"id": int(f.get("id", len(out) + 1)), "type": f.get("type", ""),
                        "color": f.get("color", "#888888").lstrip("#")[:6], "used_g": float(f.get("used_g") or 0)})
        except ValueError:
            continue
    return out


def _footprints(lines, ids: set[int]) -> dict[int, list[float]]:
    """Object ID -> [min x, min y, max x, max y] in mm, from the extrusion moves between its G-code markers."""
    boxes: dict[int, list[float]] = {}
    current = None
    x = y = 0.0
    for line in lines:
        marker = _MARKER.match(line)
        if marker:
            current = int(marker[2]) if marker[1] == "start" and int(marker[2]) in ids else None
            continue
        if not line.startswith(("G0 ", "G1 ", "G2 ", "G3 ")):
            continue
        words = {w[0]: w[1:] for w in line.split(";", 1)[0].split()[1:]}
        try:
            nx, ny, e = float(words.get("X", x)), float(words.get("Y", y)), float(words.get("E", 0))
        except ValueError:
            continue
        if current is not None and e > 0 and ("X" in words or "Y" in words):
            box = boxes.setdefault(current, [x, y, x, y])
            box[:] = min(box[0], x, nx), min(box[1], y, ny), max(box[2], x, nx), max(box[3], y, ny)
        x, y = nx, ny
    return boxes


def print_objects(path: Path, plate: int = 1) -> list[dict]:
    """Skippable objects on a sliced plate. `x`, `y`, `w`, `h` give each footprint as a fraction of the bed,
    measured from the back left corner (as seen from above), or None when unknown."""
    try:
        with zipfile.ZipFile(path) as z:
            element = _slice_plate(z, plate)
            if element is None or _meta(element).get("label_object_enabled") != "true":
                return []
            found = [(int(o.get("identify_id")), o.get("name")) for o in element.findall("object")
                     if (o.get("identify_id") or "").isdigit()]
            try:
                with z.open(f"Metadata/plate_{plate}.gcode") as gcode:
                    boxes = _footprints(io.TextIOWrapper(gcode, errors="replace"), {oid for oid, _ in found})
            except KeyError:
                boxes = {}
    except zipfile.BadZipFile:
        return []
    out = []
    for oid, name in found:
        item = {"id": oid, "name": name or f"Object {oid}", "x": None, "y": None, "w": None, "h": None}
        if oid in boxes:
            x0, y0, x1, y1 = (min(max(v / BED_MM, 0), 1) for v in boxes[oid])
            item.update(x=round(x0, 4), y=round(1 - y1, 4), w=round(x1 - x0, 4), h=round(y1 - y0, 4))
        out.append(item)
    return out
