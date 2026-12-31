"""Read what Bambu/Orca 3MF files carry besides the model: plates, previews, estimates and objects."""
import io
import json
import re
import zipfile
import difflib
import xml.etree.ElementTree as ET
from pathlib import Path



BED_MM = 256  # X1C
_MARKER = re.compile(r"; (start|stop) printing object, unique label id: (\d+)")

_WARNINGS = {"bed_temperature_too_high_than_filament":
             "Slicer warning: the programmed bed temperature reaches this filament’s heat limit. This is not the printer’s current temperature. Keep the door or lid open if recommended for this filament to reduce clog risk."}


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
    out = {"prediction": 0, "weight": 0.0, "warnings": [], "outside": False}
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
        out["outside"] = True
        out["warnings"].append("Part of the model is outside the printable area.")
    for warning in element.findall("warning"):
        message = warning.get("msg", "")
        out["warnings"].append(_WARNINGS.get(message) or message.replace("_", " ").capitalize())
    return out


def machine_settings(path: Path, plate: int = 1) -> dict:
    lines, _ = _gcode(path, plate)
    settings = _settings(lines)
    return {"nozzle_diameter": settings.get("nozzle_diameter", ""),
            "bed_type": settings.get("curr_bed_type", settings.get("bed_type", ""))}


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


_SETTING = re.compile(r"^;\s*([\w ]+)\s*[:=]\s*(.*?)\s*$")
_COMPARE = {
    "filament_type": "Filament type", "filament_settings_id": "Filament profile",
    "nozzle_temperature_initial_layer": "First-layer nozzle temperature",
    "nozzle_temperature": "Nozzle temperature", "bed_temperature_initial_layer": "First-layer bed temperature",
    "bed_temperature": "Bed temperature", "retraction_length": "Retraction length",
    "retraction_speed": "Retraction speed", "filament_retraction_length": "Filament retraction length",
    "filament_retraction_speed": "Filament retraction speed", "wipe": "Wipe",
    "wipe_distance": "Wipe distance", "filament_wipe": "Filament wipe",
    "z_hop": "Z hop", "filament_z_hop": "Filament Z hop", "filament_flow_ratio": "Flow ratio",
    "first_layer_speed": "First-layer speed", "outer_wall_speed": "Outer wall speed",
    "nozzle_diameter": "Nozzle diameter", "curr_bed_type": "Build plate",
    "filament_max_volumetric_speed": "Maximum volumetric speed", "filament_minimal_purge_on_wipe_tower": "Minimum wipe-tower purge",
    "filament_purge": "Filament purge", "flush_volumes_vector": "Flush volumes",
    "flush_multiplier": "Flush multiplier", "filament_flush_multiplier": "Filament flush multiplier",
    "machine_start_gcode": "Machine start G-code", "machine_end_gcode": "Machine end G-code",
    "filament_start_gcode": "Filament start G-code", "filament_end_gcode": "Filament end G-code",
}


def _gcode(path: Path, plate: int) -> tuple[list[str], list[int]]:
    try:
        with zipfile.ZipFile(path) as z:
            available = gcode_plates(path)
            if not available: return [], []
            chosen = plate if plate in available else available[0]
            return z.read(f"Metadata/plate_{chosen}.gcode").decode("utf-8", errors="replace").splitlines(), available
    except (zipfile.BadZipFile, KeyError):
        return [], []


def _settings(lines):
    found = {}
    for line in lines:
        if line.strip() == "; EXECUTABLE_BLOCK_START": break
        m = _SETTING.match(line)
        if m:
            key = m[1].strip().replace(" ", "_")
            if key not in found: found[key] = m[2]
    return found


def _commands(lines):
    commands = [i for i, line in enumerate(lines) if line and line[0] in "GMT" and not line.startswith("G-code")]
    if not commands: return [], []
    start = next((i for i, line in enumerate(lines) if "EXECUTABLE_BLOCK_START" in line), None)
    if start is None: start = commands[0]
    object = next((i for i, line in enumerate(lines) if re.search(r";\s*start printing object|; CHANGE_LAYER|; LAYER_CHANGE|; LAYER:|;TYPE:", line, re.I)), None)
    end = next((i for i, line in enumerate(lines) if re.search(r";\s*(end print|end_print|end gcode|end_gcode)|; EXECUTABLE_BLOCK_END", line, re.I)), None)
    if end is None:
        end = max(start, len(lines) - 35)
    return lines[start:min(object or end, start + 100)], lines[max(end, len(lines) - 45):]


def compare(left: Path, right: Path, left_plate: int = 1, right_plate: int = 1) -> dict:
    a, ap = _gcode(left, left_plate); b, bp = _gcode(right, right_plate)
    if not a or not b:
        raise ValueError("Both files must contain sliced G-code. Choose a .gcode.3mf for each side.")
    sa, sb = _settings(a), _settings(b)
    values = []
    for k, label in _COMPARE.items():
        values.append({"key": k, "label": label, "left": sa.get(k, ""), "right": sb.get(k, "")})
    for k in sorted((sa.keys() | sb.keys()) - _COMPARE.keys()):
        if any(word in k for word in ("retract", "wipe", "z_hop", "purge", "filament_start_gcode", "filament_end_gcode")):
            values.append({"key": k, "label": k.replace("_", " ").capitalize(), "left": sa.get(k, ""), "right": sb.get(k, "")})
    start_a, end_a = _commands(a); start_b, end_b = _commands(b)
    def diff(x, y):
        return "\n".join(difflib.unified_diff(x, y, fromfile="working", tofile="LANtern", n=2, lineterm=""))
    diagnostics = []
    for k, label in _COMPARE.items():
        if k not in {"retraction_length", "retraction_speed", "wipe", "wipe_distance", "z_hop", "filament_retraction_length",
                     "filament_retraction_speed", "filament_wipe", "filament_z_hop", "filament_purge", "flush_volumes_vector",
                     "flush_multiplier", "filament_flush_multiplier", "filament_minimal_purge_on_wipe_tower"}: continue
        if sa.get(k) != sb.get(k):
            diagnostics.append(f"{label}: {sa.get(k) or 'not listed'} → {sb.get(k) or 'not listed'}.")
    def commands_summary(lines):
        grouped = {}
        for line in lines:
            match = re.match(r"^(G(?:0|1|10|11)|M(?:104|109|140|190|106|107|620|621|622|900)|T\d+)\b([^;]*)", line.strip(), re.I)
            if not match: continue
            cmd = match[1].upper()
            if cmd.startswith("T"): cmd = "T (tool change)"
            if cmd == "M900": cmd = "M900 (pressure advance)"
            grouped[cmd] = grouped.get(cmd, 0) + 1
        return grouped
    ca, cb = commands_summary(start_a), commands_summary(start_b)
    for key in sorted(ca.keys() | cb.keys()):
        if ca.get(key, 0) != cb.get(key, 0):
            diagnostics.append(f"Start G-code {key}: {ca.get(key, 0)} → {cb.get(key, 0)} commands.")
    if not diagnostics: diagnostics.append("No differences found in the listed nozzle, purge or retraction settings; this does not rule out a hardware cause.")
    return {"left_plate": left_plate if left_plate in ap else ap[0], "right_plate": right_plate if right_plate in bp else bp[0],
            "values": values, "start_diff": diff(start_a, start_b), "end_diff": diff(end_a, end_b),
            "left_plates": ap, "right_plates": bp, "diagnostics": diagnostics}


def toolpath(path: Path, plate: int = 1, layer: int = 0) -> dict:
    lines, available = _gcode(path, plate)
    if not lines: raise ValueError("This file does not contain sliced G-code.")
    heights = []
    pending = False
    for line in lines:
        m = re.match(r";\s*(?:Z_HEIGHT|Z):\s*([0-9.]+)", line, re.I)
        if re.match(r";\s*(?:LAYER_CHANGE|CHANGE_LAYER|LAYER:)", line, re.I):
            if pending: heights.append(heights[-1] if heights else 0)
            pending = True
        if m and pending:
            heights.append(round(float(m[1]), 3)); pending = False
    if pending: heights.append(heights[-1] if heights else 0)
    if not heights:
        for line in lines:
            m = re.match(r";\s*LAYER:\s*(\d+)", line, re.I)
            if m: heights.append(float(m[1]))
    chosen = max(0, min(layer, max(0, len(heights) - 1)))
    segments = []
    x = y = z = e = 0.0
    extruder = 0
    relative = False
    layer_index = -1
    current_type = "other"
    speed = 0.0
    for line in lines:
        if re.match(r";\s*(?:LAYER_CHANGE|CHANGE_LAYER|LAYER:)", line, re.I):
            layer_index += 1
        if line.startswith(";TYPE:"):
            current_type = line[6:].strip().lower()
        if line.startswith(("M620 S", "T")) and re.match(r"^(?:M620 S|T)(\d+)", line):
            m = re.match(r"^(?:M620 S|T)(\d+)", line)
            if m and int(m[1]) < 16: extruder = int(m[1])
        if line.startswith(("M82", "M83")): relative = line.startswith("M83")
        if not line.startswith(("G0 ", "G1 ", "G2 ", "G3 ")): continue
        words = {w[0]: w[1:] for w in line.split(";", 1)[0].split()[1:]}
        try:
            nx, ny, nz = float(words.get("X", x)), float(words.get("Y", y)), float(words.get("Z", z))
            ne = float(words.get("E", e if not relative else 0))
            if "F" in words: speed = float(words["F"])
        except ValueError: continue
        if layer_index == chosen and ("X" in words or "Y" in words):
            active = "travel" if "E" not in words or (ne <= 0 if relative else ne <= e) else current_type
            if len(segments) < 15000 and (abs(nx - x) + abs(ny - y) > 0.001):
                segments.append([round(x, 2), round(y, 2), round(nx, 2), round(ny, 2), extruder, active, round(speed, 1)])
        if "E" in words: e = ne if not relative else e + ne
        x, y, z = nx, ny, nz
    if not heights:
        heights = [0] * max(1, layer_index + 1)
    return {"layer": chosen, "layers": len(heights), "heights": heights, "segments": segments, "plate": plate if plate in available else available[0]}
