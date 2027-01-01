"""Read and paint STL/3MF triangle meshes without changing their geometry."""
import io
import math
import re
import copy
import struct
import zipfile
import xml.etree.ElementTree as ET

ET.register_namespace("", "http://schemas.microsoft.com/3dmanufacturing/core/2015/02")


MODEL = "3D/3dmodel.model"
NS = "http://schemas.microsoft.com/3dmanufacturing/core/2015/02"
PAINT = {1: "4", 2: "8", 3: "0C", 4: "1C"}


def tag(element):
    return element.tag.rsplit("}", 1)[-1]


def children(element, name):
    return [e for e in element if tag(e) == name]


def _color(value):
    return next((i for i, code in PAINT.items() if value == code), 1)


def _mesh(element):
    vertices = []
    for group in children(element, "vertices"):
        for v in children(group, "vertex"):
            vertices.append([float(v.get(k, "0")) for k in ("x", "y", "z")])
    triangles = []
    for group in children(element, "triangles"):
        for t in children(group, "triangle"):
            attrs = {k: v for k, v in t.attrib.items() if k not in ("v1", "v2", "v3")}
            triangles.append({"v": [int(t.get(k)) for k in ("v1", "v2", "v3")],
                              "color": _color(t.get("paint_color", "")), "attrs": attrs})
    return vertices, triangles


def refine(vertices, triangles):
    """Split large, unpainted facets deterministically for a usable brush without changing the model."""
    if not triangles or any(t.get("color", 1) != 1 or t.get("attrs", {}).get("paint_color") or t.get("attrs", {}).get("paint_supports") for t in triangles):
        return vertices, triangles
    if len(triangles) >= 16000:
        return vertices, triangles
    vertices = [v[:] for v in vertices]
    indices = {tuple(round(n, 6) for n in v): i for i, v in enumerate(vertices)}

    def midpoint(a, b):
        p = [(a[i] + b[i]) / 2 for i in range(3)]
        key = tuple(round(n, 6) for n in p)
        if key not in indices:
            indices[key] = len(vertices); vertices.append(p)
        return indices[key]

    def split(t, depth):
        a, b, c = t["v"]
        if depth >= 4 or max(math.dist(vertices[a], vertices[b]), math.dist(vertices[b], vertices[c]),
                             math.dist(vertices[c], vertices[a])) <= 5:
            return [t]
        ab, bc, ca = midpoint(vertices[a], vertices[b]), midpoint(vertices[b], vertices[c]), midpoint(vertices[c], vertices[a])
        out = []
        for tri in ((a, ab, ca), (ab, b, bc), (ca, bc, c), (ab, bc, ca)):
            out.extend(split(t | {"v": list(tri)}, depth + 1))
        return out

    out = []
    for i, t in enumerate(triangles):
        if len(out) + 4 ** 4 > 16000:
            out.extend(triangles[i:])
            break
        out.extend(split(t, 0))
    return vertices, out


def _stl(data):
    vertices, indices, triangles = [], {}, []

    def vertex(x, y, z):
        key = tuple(round(float(n), 6) for n in (x, y, z))
        if key not in indices:
            indices[key] = len(vertices)
            vertices.append(list(key))
        return indices[key]

    if len(data) >= 84 and len(data) == 84 + struct.unpack_from("<I", data, 80)[0] * 50:
        for i in range(struct.unpack_from("<I", data, 80)[0]):
            row = struct.unpack_from("<12fH", data, 84 + i * 50)
            triangles.append({"v": [vertex(*row[j:j+3]) for j in (3, 6, 9)], "color": 1})
    else:
        current = []
        for line in data.decode("utf-8", errors="replace").splitlines():
            p = line.split()
            if len(p) == 4 and p[0].lower() == "vertex":
                current.append(vertex(*p[1:4]))
            elif p and p[0].lower() == "endfacet" and len(current) == 3:
                triangles.append({"v": current, "color": 1}); current = []
    if not triangles:
        raise ValueError("No STL triangles were found.")
    vertices, triangles = refine(vertices, triangles)
    return {"id": 1, "name": "Model", "vertices": vertices, "triangles": triangles}


def objects(data, filename):
    if filename.lower().endswith(".stl"):
        return [_stl(data)]
    if not zipfile.is_zipfile(io.BytesIO(data)):
        raise ValueError("Painting requires an STL or an unsliced 3MF.")
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        if any(n.endswith(".gcode") for n in z.namelist()):
            raise ValueError("This file is already sliced. Choose the original unsliced STL or 3MF.")
        names = [n for n in z.namelist() if n.lower().endswith(".model")]
        if not names:
            raise ValueError("No 3MF model geometry was found.")
        if MODEL in names: names.remove(MODEL); names.insert(0, MODEL)
        names_by_id = {}
        if "Metadata/model_settings.config" in z.namelist():
            root = ET.fromstring(z.read("Metadata/model_settings.config"))
            for obj in children(root, "object"):
                meta = {m.get("key"): m.get("value", "") for m in children(obj, "metadata")}
                names_by_id[obj.get("id")] = meta.get("name", "")
        result = []
        for path in names:
            root = ET.fromstring(z.read(path))
            for resources in children(root, "resources"):
                for obj in children(resources, "object"):
                    meshes = children(obj, "mesh")
                    if not meshes: continue
                    vertices, triangles = _mesh(meshes[0])
                    vertices, triangles = refine(vertices, triangles)
                    if not triangles: continue
                    oid = obj.get("id")
                    if not oid or not oid.isdigit(): continue
                    result.append({"id": int(oid), "name": names_by_id.get(oid) or obj.get("name") or f"Object {oid}",
                                   "vertices": vertices, "triangles": triangles})
        if not result:
            raise ValueError("No paintable mesh was found.")
        return result


def validate(data, filename):
    found = objects(data, filename)
    issues = []
    triangles = 0
    for obj in found:
        verts = obj["vertices"]; tris = obj["triangles"]; triangles += len(tris)
        edges = {}; degenerate = 0; thin = 0; graph = {}
        for tri in tris:
            a, b, c = tri["v"]
            for x in (a,b,c): graph.setdefault(x,set()).update({a,b,c}-{x})
            if len({a,b,c}) < 3 or not any(abs((verts[b][i]-verts[a][i])*(verts[c][j]-verts[a][j]) -
                (verts[b][j]-verts[a][j])*(verts[c][i]-verts[a][i])) > 1e-10 for i,j in ((0,1),(1,2),(2,0))):
                degenerate += 1
            for x,y in ((a,b),(b,c),(c,a)):
                if 0 < math.dist(verts[x],verts[y]) < 0.2: thin += 1
                edge = tuple(sorted((tuple(round(n,6) for n in verts[x]), tuple(round(n,6) for n in verts[y]))))
                edges[edge] = edges.get(edge,0)+1
        unseen = set(graph); components = 0
        while unseen:
            components += 1; stack = [unseen.pop()]
            while stack:
                for n in graph.get(stack.pop(),set()) & unseen: unseen.remove(n); stack.append(n)
        extent = max(max(v[i] for v in verts)-min(v[i] for v in verts) for i in range(3)) if verts else 0
        for code, count, message in (
            ("degenerate", degenerate, "Degenerate triangles can be removed safely."),
            ("open", sum(n == 1 for n in edges.values()), "Open edges may indicate holes; inspect before printing."),
            ("nonmanifold", sum(n > 2 for n in edges.values()), "Edges shared by more than two triangles may need manual repair."),
            ("disconnected", max(0,components-1), "Disconnected shells were found; confirm they are intentional."),
            ("thin", thin, "Very short edges may be thinner than a typical nozzle; inspect them."),
            ("units", int(extent > 1000 or 0 < extent < 1), "Model size is suspicious; verify millimetres before slicing.")):
            if count: issues.append({"object":obj["id"], "code":code, "message":message, "count":count})
    return {"issues":issues, "triangles":triangles, "repairable":any(i["code"]=="degenerate" for i in issues)}


def repair(data, filename):
    if filename.lower().endswith(".stl"):
        obj = _stl(data); out = io.BytesIO(); vertices = obj["vertices"]
        good = []
        for tri in obj["triangles"]:
            a,b,c = tri["v"]
            if len({a,b,c}) == 3 and any(abs((vertices[b][i]-vertices[a][i])*(vertices[c][j]-vertices[a][j]) -
                (vertices[b][j]-vertices[a][j])*(vertices[c][i]-vertices[a][i])) > 1e-10 for i,j in ((0,1),(1,2),(2,0))):
                good.append(tri)
        if not good: raise ValueError("No usable triangles remain.")
        out.write(b"LANtern repaired mesh".ljust(80,b"\0")); out.write(struct.pack("<I",len(good)))
        for tri in good:
            coords = [n for i in tri["v"] for n in vertices[i]]
            out.write(struct.pack("<12fH",0,0,0,*coords,0))
        return out.getvalue()
    if not zipfile.is_zipfile(io.BytesIO(data)): raise ValueError("Repair supports STL and 3MF.")
    source, output = io.BytesIO(data), io.BytesIO()
    with zipfile.ZipFile(source) as z, zipfile.ZipFile(output,"w",zipfile.ZIP_DEFLATED) as out:
        for item in z.infolist():
            content = z.read(item)
            if item.filename.lower().endswith(".model"):
                root = ET.fromstring(content)
                for mesh in root.iter():
                    if tag(mesh) != "mesh": continue
                    verts, tris = _mesh(mesh)
                    for group in children(mesh,"triangles"):
                        for tri in list(group):
                            a,b,c = [int(tri.get(k)) for k in ("v1","v2","v3")]
                            if len({a,b,c}) < 3 or not any(abs((verts[b][i]-verts[a][i])*(verts[c][j]-verts[a][j]) -
                                (verts[b][j]-verts[a][j])*(verts[c][i]-verts[a][i])) > 1e-10 for i,j in ((0,1),(1,2),(2,0))):
                                group.remove(tri)
                content = ET.tostring(root,encoding="utf-8",xml_declaration=True)
            out.writestr(item,content)
    return output.getvalue()


def _element(parent, tag_name, **attrs):
    return ET.SubElement(parent, tag_name, {k: str(v) for k, v in attrs.items()})


def _wrap(stl):
    root = ET.Element("model", {"xmlns": NS, "unit": "millimeter", "xml:lang": "en-US"})
    _element(root, "metadata", name="Application").text = "BambuStudio-01.10.01.50"
    obj = _element(_element(root, "resources"), "object", id=1, type="model")
    mesh = _element(obj, "mesh")
    vertices = _element(mesh, "vertices")
    for x, y, z in stl["vertices"]:
        _element(vertices, "vertex", x=x, y=y, z=z)
    triangles = _element(mesh, "triangles")
    for t in stl["triangles"]:
        _element(triangles, "triangle", v1=t["v"][0], v2=t["v"][1], v3=t["v"][2])
    xs, ys, zs = ([v[i] for v in stl["vertices"]] for i in range(3))
    transform = [1, 0, 0, 0, 1, 0, 0, 0, 1, 128 - (min(xs) + max(xs)) / 2,
                 128 - (min(ys) + max(ys)) / 2, -min(zs)]
    _element(_element(root, "build"), "item", objectid=1, transform=" ".join(f"{v:g}" for v in transform))
    content = '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/></Types>'
    rels = '<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Target="/3D/3dmodel.model" Id="rel0" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/></Relationships>'
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr(MODEL, ET.tostring(root, encoding="utf-8", xml_declaration=True))
        z.writestr("[Content_Types].xml", content); z.writestr("_rels/.rels", rels)
    return out.getvalue()


def paint(data, filename, colors, support=False):
    if not isinstance(colors, dict) or not colors:
        raise ValueError("Paint at least one facet before slicing.")
    if filename.lower().endswith(".stl"):
        data = _wrap(_stl(data))
    if not zipfile.is_zipfile(io.BytesIO(data)):
        raise ValueError("Painting requires an STL or an unsliced 3MF.")
    source = io.BytesIO(data)
    output = io.BytesIO()
    with zipfile.ZipFile(source) as z, zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED) as out:
        if any(n.endswith(".gcode") for n in z.namelist()):
            raise ValueError("This file is already sliced.")
        names = z.namelist()
        paths = [n for n in names if n.lower().endswith(".model")]
        if MODEL in paths: paths.remove(MODEL); paths.insert(0, MODEL)
        remaining = {str(k): v for k, v in colors.items()}
        for item in z.infolist():
            content = z.read(item)
            if item.filename in paths and remaining:
                root = ET.fromstring(content)
                for resources in children(root, "resources"):
                    for obj in children(resources, "object"):
                        oid = obj.get("id")
                        if oid not in remaining: continue
                        selected = remaining.pop(oid)
                        if not isinstance(selected, dict): raise ValueError("Invalid facet colours.")
                        meshes = children(obj, "mesh")
                        if not meshes: raise ValueError("The selected object has no mesh.")
                        groups = children(meshes[0], "triangles")
                        if not groups: raise ValueError("The selected object has no triangles.")
                        original = [t for g in groups for t in children(g, "triangle")]
                        if any(t.get("paint_color") or t.get("paint_supports") for t in original):
                            triangles = original
                        else:
                            vertices, refined = refine(*_mesh(meshes[0]))
                            vg = children(meshes[0], "vertices")
                            if not vg: raise ValueError("The selected object has no vertices.")
                            old_count = len(children(vg[0], "vertex"))
                            for v in vertices[old_count:]:
                                _element(vg[0], "vertex", x=v[0], y=v[1], z=v[2])
                            for g in groups:
                                for t in list(g): g.remove(t)
                            triangles = []
                            for t in refined:
                                attrs = t.get("attrs", {})
                                tri = _element(groups[0], "triangle", **(attrs | {"v1": t["v"][0], "v2": t["v"][1], "v3": t["v"][2]}))
                                triangles.append(tri)
                        for key, color in selected.items():
                            if not str(key).isdigit() or int(key) >= len(triangles) or str(color) not in ({"0", "1", "2"} if support else {"1", "2", "3", "4"}):
                                raise ValueError("Invalid facet or filament colour.")
                            t = triangles[int(key)]
                            if support:
                                if int(color) == 0: t.attrib.pop("paint_supports", None)
                                else: t.set("paint_supports", {1: "4", 2: "8"}[int(color)])
                            else: t.set("paint_color", PAINT[int(color)])
                        if not any(tag(m) == "metadata" and m.get("name") == "Application" for m in root):
                            marker = ET.Element("metadata", {"name": "Application"})
                            marker.text = "BambuStudio-01.10.01.50"; root.insert(0, marker)
                content = ET.tostring(root, encoding="utf-8", xml_declaration=True)
            out.writestr(item, content)
        if remaining: raise ValueError("The selected object was not found.")
    return output.getvalue()


def transform(data, filename, edits):
    if not isinstance(edits, dict): raise ValueError("Transform settings must be an object.")
    if filename.lower().endswith(".stl"): data = _wrap(_stl(data))
    source, output = io.BytesIO(data), io.BytesIO()
    with zipfile.ZipFile(source) as z, zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED) as out:
        if any(n.endswith(".gcode") for n in z.namelist()): raise ValueError("Cannot edit a sliced file.")
        names = [n for n in z.namelist() if n.lower().endswith(".model")]
        if MODEL in names: names.remove(MODEL); names.insert(0, MODEL)
        remaining = {str(k): v for k, v in edits.items()}
        for item in z.infolist():
            content = z.read(item)
            if item.filename in names and remaining:
                root = ET.fromstring(content)
                for resources in children(root, "resources"):
                    for obj in children(resources, "object"):
                        oid = obj.get("id")
                        if oid not in remaining: continue
                        edit = remaining.pop(oid)
                        if not isinstance(edit, dict): raise ValueError("Invalid object transform.")
                        for key in edit:
                            if key not in ("x", "y", "z", "scale", "rotation", "duplicate"): raise ValueError(f"Unknown transform {key}")
                        dx, dy, dz = (float(edit.get(k, 0)) for k in ("x", "y", "z"))
                        scale = float(edit.get("scale", 1))
                        if not 0.01 <= scale <= 100: raise ValueError("Scale must be between 0.01 and 100.")
                        angle = math.radians(float(edit.get("rotation", 0)))
                        if not all(math.isfinite(n) for n in (dx, dy, dz, scale, angle)): raise ValueError("Transform must be finite.")
                        for model_mesh in children(obj, "mesh"):
                            for group in children(model_mesh, "vertices"):
                                for v in children(group, "vertex"):
                                    vx, vy, vz = (float(v.get(k, "0")) for k in ("x", "y", "z"))
                                    v.set("x", str((vx * math.cos(angle) - vy * math.sin(angle)) * scale + dx))
                                    v.set("y", str((vx * math.sin(angle) + vy * math.cos(angle)) * scale + dy))
                                    v.set("z", str(vz * scale + dz))
                        if edit.get("duplicate"):
                            dup = copy.deepcopy(obj)
                            ids = [int(o.get("id")) for o in children(resources, "object") if (o.get("id") or "").isdigit()]
                            dup.set("id", str(max(ids) + 1))
                            resources.append(dup)
                            for build in children(root, "build"):
                                _element(build, "item", objectid=dup.get("id"), transform="1 0 0 0 1 0 0 0 1 30 0 0")
                content = ET.tostring(root, encoding="utf-8", xml_declaration=True)
            out.writestr(item, content)
        if remaining: raise ValueError("Object was not found.")
    return output.getvalue()


def _project_root(z):
    name = "Metadata/model_settings.config"
    return ET.fromstring(z.read(name)) if name in z.namelist() else ET.Element("config")


def project(data, filename, operation, plate=1, source=1, object_id=0, name=""):
    if filename.lower().endswith(".stl"): data = _wrap(_stl(data))
    source_data, output = io.BytesIO(data), io.BytesIO()
    with zipfile.ZipFile(source_data) as z, zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED) as out:
        if any(n.endswith(".gcode") for n in z.namelist()): raise ValueError("Cannot edit a sliced file.")
        root = _project_root(z)
        if not children(root, "plate") and operation in ("add", "rename", "delete", "move"):
            first = _element(root, "plate")
            _element(first, "metadata", key="plater_id", value="1")
            _element(first, "metadata", key="plater_name", value="Plate 1")
            for item in z.infolist():
                if item.filename.lower().endswith(".model"):
                    model = ET.fromstring(z.read(item))
                    for resources in children(model, "resources"):
                        for obj in children(resources, "object"):
                            if not children(obj, "mesh"): continue
                            oid = obj.get("id")
                            if oid:
                                if not any(o.get("id") == oid for o in children(root, "object")):
                                    o = _element(root, "object", id=oid)
                                    _element(o, "metadata", key="name", value=obj.get("name") or f"Object {oid}")
                                inst = _element(first, "model_instance")
                                _element(inst, "metadata", key="object_id", value=oid)
        if operation not in ("add", "delete", "rename", "move", "delete_object"):
            raise ValueError("Unsupported project operation.")
        if operation == "delete_object":
            for item in z.infolist():
                content = z.read(item)
                if item.filename == "Metadata/model_settings.config": continue
                if item.filename.lower().endswith(".model"):
                    model = ET.fromstring(content)
                    for resources in children(model, "resources"):
                        for obj in children(resources, "object"):
                            if obj.get("id") == str(object_id): resources.remove(obj)
                    for build in children(model, "build"):
                        for obj in children(build, "item"):
                            if obj.get("objectid") == str(object_id): build.remove(obj)
                    content = ET.tostring(model, encoding="utf-8", xml_declaration=True)
                out.writestr(item, content)
            for p in children(root, "plate"):
                for instance in children(p, "model_instance"):
                    if any(m.get("key") == "object_id" and m.get("value") == str(object_id) for m in children(instance, "metadata")):
                        p.remove(instance)
            for obj in children(root, "object"):
                if obj.get("id") == str(object_id): root.remove(obj)
        else:
            for item in z.infolist():
                if item.filename != "Metadata/model_settings.config": out.writestr(item, z.read(item))
            plates = children(root, "plate")
            def index(p):
                return next((int(m.get("value", "0")) for m in children(p, "metadata") if m.get("key") == "plater_id"), 0)
            selected = next((p for p in plates if index(p) == plate), None)
            if operation == "add":
                if selected: raise ValueError("That plate already exists.")
                selected = _element(root, "plate")
                _element(selected, "metadata", key="plater_id", value=plate)
                _element(selected, "metadata", key="plater_name", value=name or f"Plate {plate}")
                for obj in children(root, "object"):
                    if not any(any(m.get("key") == "object_id" and m.get("value") == obj.get("id") for m in children(i, "metadata"))
                               for p in plates for i in children(p, "model_instance")):
                        inst = _element(selected, "model_instance")
                        _element(inst, "metadata", key="object_id", value=obj.get("id"))
            elif operation == "rename":
                if selected is None: raise ValueError("Plate not found.")
                for m in children(selected, "metadata"):
                    if m.get("key") == "plater_name": m.set("value", name); break
                else: _element(selected, "metadata", key="plater_name", value=name)
            elif operation == "delete":
                if selected is None or len(plates) <= 1: raise ValueError("Cannot delete the only plate.")
                root.remove(selected)
            elif operation == "move":
                if selected is None: raise ValueError("Destination plate not found.")
                origin = next((p for p in plates if index(p) == source), None)
                if origin is None: raise ValueError("Source plate not found.")
                if origin is selected: return data
                for inst in children(origin, "model_instance"):
                    if any(m.get("key") == "object_id" and m.get("value") == str(object_id) for m in children(inst, "metadata")):
                        origin.remove(inst); selected.append(inst); break
                else: raise ValueError("Object not found on source plate.")
        config_name = "Metadata/model_settings.config"
        out.writestr(config_name, ET.tostring(root, encoding="utf-8", xml_declaration=True))
    return output.getvalue()
