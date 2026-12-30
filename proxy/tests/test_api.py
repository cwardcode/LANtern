import asyncio
import json
import os
import subprocess
import sys
import zipfile

import httpx
import pytest
from fastapi.testclient import TestClient

from app import config, profiles, slicer
from app.main import app
from app.providers.base import ModelSummary
from app.providers.makerworld import MakerWorldProvider

client = TestClient(app)


def test_health():
    assert client.get("/health").json()["ok"] is True


def test_empty_mqtt_port_uses_default(tmp_path):
    env = {**os.environ, "HA_MQTT_PORT": "", "DATA_DIR": str(tmp_path)}
    result = subprocess.run(
        [sys.executable, "-c", "from app.config import HA_MQTT_PORT; print(HA_MQTT_PORT)"],
        env=env, text=True, capture_output=True, check=True,
    )
    assert result.stdout.strip() == "1883"


def test_auth_required(monkeypatch):
    monkeypatch.setattr(config, "API_TOKEN", "secret")
    assert client.get("/api/profiles").status_code == 401


def test_search_interleaves(monkeypatch):
    class P:
        def __init__(self, name, n):
            self.name, self.n = name, n

        async def search(self, q, page=1, sort="relevant", nsfw=False):
            return [ModelSummary(provider=self.name, id=str(i), title=q) for i in range(self.n)]

    monkeypatch.setattr("app.main.all_providers", lambda: {"a": P("a", 2), "b": P("b", 3)})
    r = client.get("/api/search", params={"q": "x"}).json()
    assert [x["provider"] for x in r] == ["a", "b", "a", "b", "b"]


def test_search_reports_provider_failures(monkeypatch):
    class Broken:
        async def search(self, *args):
            raise RuntimeError("unavailable")

    class Empty:
        async def search(self, *args):
            return []

    monkeypatch.setattr("app.main.all_providers", lambda: {"broken": Broken(), "empty": Empty()})
    result = client.get("/api/search")
    assert result.status_code == 200 and result.json() == []
    assert result.headers["X-LANtern-Failed-Providers"] == "broken"
    monkeypatch.setattr("app.main.all_providers", lambda: {"broken": Broken()})
    assert client.get("/api/search").status_code == 502


def test_profile_inheritance(tmp_path, monkeypatch):
    base = tmp_path / "BBL" / "process"
    base.mkdir(parents=True)
    (base / "parent.json").write_text(json.dumps({"name": "parent", "layer_height": "0.2", "wall": "2"}))
    (base / "child.json").write_text(json.dumps({"name": "child", "inherits": "parent", "wall": "3"}))
    monkeypatch.setattr(config, "ORCA_PROFILES", tmp_path)
    profiles._index.cache_clear()
    assert profiles.resolve("process", "child") == {"name": "child", "layer_height": "0.2", "wall": "3"}
    with pytest.raises(KeyError):
        profiles.resolve("process", "nope")
    (base / "start.json").write_text(json.dumps({"name": "start", "instantiation": "false", "start_gcode": "M620"}))
    (base / "printer.json").write_text(json.dumps({"name": "printer", "inherits": "child", "include": ["start"]}))
    profiles._index.cache_clear()
    assert profiles.resolve("process", "printer") == {
        "name": "printer", "layer_height": "0.2", "wall": "3", "start_gcode": "M620"}
    profiles._index.cache_clear()


def test_query_token_auth(monkeypatch):
    monkeypatch.setattr(config, "API_TOKEN", "secret")
    assert client.get("/api/profiles", params={"token": "secret"}).status_code == 200


def test_nsfw_filtered_by_default(monkeypatch):
    class P:
        async def search(self, q, page=1, sort="relevant", nsfw=False):
            items = [ModelSummary(provider="p", id="1", title="a"), ModelSummary(provider="p", id="2", title="b", nsfw=True)]
            return items if nsfw else [i for i in items if not i.nsfw]

    monkeypatch.setattr("app.main.all_providers", lambda: {"p": P()})
    assert len(client.get("/api/search").json()) == 1
    assert len(client.get("/api/search", params={"nsfw": "true"}).json()) == 2


def test_cults3d_search_and_explicit_import_fallback(monkeypatch):
    import asyncio

    from app.providers.cults3d import Cults3DProvider
    from app.providers.base import ProviderUnsupported

    p = Cults3DProvider()

    async def fake(query, variables):
        assert ("creationsSearchBatch" in query) == ("q" in variables)
        assert ("onlySafe: $safe" in query) == ("q" in variables)
        return {"batch": {"results": [
            {"identifier": "abc", "name": "Vase", "url": "u", "safe": True,
             "illustrationImageUrl": "i", "likesCount": 4, "creator": {"nick": "me"}},
            {"identifier": "adult", "name": "Adult", "safe": False},
            {"identifier": "unknown", "name": "Unknown"},
        ]}}

    monkeypatch.setattr(p, "_gql", fake)
    r = asyncio.run(p.search("vase"))
    assert len(r) == 1 and r[0].id == "abc" and r[0].author == "me" and r[0].likes == 4
    assert [m.nsfw for m in asyncio.run(p.search("", nsfw=True))] == [False, True, True]
    with pytest.raises(ProviderUnsupported, match="Import"):
        asyncio.run(p.files("abc"))
    monkeypatch.setattr("app.main.all_providers", lambda: {"cults3d": p})
    assert client.get("/api/models/cults3d/abc/files").status_code == 501


def test_printables_contract_shapes_and_safety(monkeypatch):
    import asyncio
    from app.providers.printables import PrintablesProvider

    p = PrintablesProvider()
    calls = []

    async def fake(query, variables):
        calls.append((query, variables))
        if "searchPrints2" in query:
            return {"result": {"items": [{"id": 1, "name": "safe", "nsfw": False},
                                         {"id": 2, "name": "unknown"}]}}
        if "print(id" in query:
            return {"print": {"otherFiles": [{"id": 9, "name": "model.3mf", "fileSize": 12}]}}
        return {"getDownloadLink": {"ok": True, "output": {
            "link": "https://cdn/bundle", "files": [{"id": 9, "link": "https://cdn/x"}]}}}

    monkeypatch.setattr(p, "_gql", fake)
    assert [m.id for m in asyncio.run(p.search("vase", sort="newest"))] == ["1"]
    assert calls[-1][1]["ordering"] == "latest"
    assert asyncio.run(p.files("1"))[0].id == "other:9"
    assert asyncio.run(p.download_url("1", "other:9")) == "https://cdn/x"
    assert calls[-1][1] == {"printId": "1", "source": "model_detail",
                            "files": [{"fileType": "other", "ids": ["9"]}]}


def test_myminifactory_files_and_download_metadata(monkeypatch):
    import asyncio
    from app.providers.myminifactory import MyMiniFactoryProvider

    p = MyMiniFactoryProvider()
    seen = []

    async def fake(path, params=None):
        seen.append(path)
        if path == "/objects/10/files":
            return {"items": [{"id": 2, "filename": "model.stl", "size": 42}]}
        assert path == "/files/2"
        return {"download_url": "https://cdn.example/model.stl"}

    monkeypatch.setattr(p, "_get", fake)
    assert asyncio.run(p.download_url("10", "2")) == "https://cdn.example/model.stl"
    assert seen == ["/objects/10/files", "/files/2"]
    with pytest.raises(RuntimeError, match="not found"):
        asyncio.run(p.download_url("10", "3"))


def test_cults3d_enabled_only_with_credentials(monkeypatch):
    from app.providers.cults3d import Cults3DProvider

    monkeypatch.setattr(config, "CULTS_USER", "")
    assert not Cults3DProvider().enabled
    monkeypatch.setattr(config, "CULTS_USER", "u")
    monkeypatch.setattr(config, "CULTS_KEY", "k")
    assert Cults3DProvider().enabled


def test_makerworld_search_maps_results_and_filters_nsfw(monkeypatch):
    seen = []

    def handler(request):
        seen.append(dict(request.url.params))
        hit = {"id": 7, "title": "原名", "titleTranslated": "Clip", "slug": "clip", "cover": "https://x/c.jpg",
               "likeCount": 3, "nsfw": False, "designCreator": {"name": "a"}}
        return httpx.Response(200, json={"hits": [hit, {"id": 8, "title": "b", "nsfw": True}]})

    client_class = httpx.AsyncClient
    monkeypatch.setattr(httpx, "AsyncClient", lambda **kw: client_class(transport=httpx.MockTransport(handler), **kw))
    search = MakerWorldProvider().search
    items = asyncio.run(search("clip", page=2, sort="popular"))
    assert [(m.id, m.title, m.url) for m in items] == [("7", "Clip", "https://makerworld.com/en/models/7-clip")]
    assert seen[0] == {"keyword": "clip", "limit": "20", "offset": "20", "orderBy": "likeCount"}
    assert len(asyncio.run(search("", sort="newest", nsfw=True))) == 2
    assert seen[1]["orderBy"] == "newUploads"


def test_sanitize_3mf_drops_auto_values(tmp_path):
    model = tmp_path / "m.3mf"
    settings = {"raft_first_layer_expansion": "-1", "ironing_fan_speed": ["-1"], "wall_loops": "2"}
    with zipfile.ZipFile(model, "w") as z:
        z.writestr(slicer.PROJECT_SETTINGS, json.dumps(settings))
        z.writestr("3D/3dmodel.model", "<model/>")
    out = slicer.sanitize_3mf(model, tmp_path / "clean.3mf")
    with zipfile.ZipFile(out) as z:
        assert json.loads(z.read(slicer.PROJECT_SETTINGS)) == {"wall_loops": "2"}
        assert z.read("3D/3dmodel.model") == b"<model/>"
    assert slicer.sanitize_3mf(out, tmp_path / "again.3mf") == out
