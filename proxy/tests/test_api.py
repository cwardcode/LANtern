import json

import pytest
from fastapi.testclient import TestClient

from app import config, profiles
from app.main import app
from app.providers.base import ModelSummary

client = TestClient(app)


def test_health():
    assert client.get("/health").json()["ok"] is True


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


def test_cults3d_maps_results_and_skips_paid_files(monkeypatch):
    import asyncio

    from app.providers.cults3d import Cults3DProvider

    p = Cults3DProvider()

    async def fake(query, variables):
        if "creationsBatch" in query:
            return {"creationsBatch": {"results": [{"identifier": "abc", "name": "Vase", "url": "u",
                                                    "illustrationImageUrl": "i", "likesCount": 4, "creator": {"nick": "me"}}]}}
        return {"creation": {"blueprints": [{"identifier": "1", "fileUrl": "https://x/y/vase.stl?sig=1"},
                                            {"identifier": "2", "fileUrl": None}]}}

    monkeypatch.setattr(p, "_gql", fake)
    r = asyncio.run(p.search("vase"))
    assert r[0].id == "abc" and r[0].author == "me" and r[0].likes == 4
    files = asyncio.run(p.files("abc"))
    assert [(f.name, f.kind) for f in files] == [("vase.stl", "stl")]
    assert asyncio.run(p.download_url("abc", "1")).startswith("https://x/y/vase.stl")


def test_cults3d_enabled_only_with_credentials(monkeypatch):
    from app.providers.cults3d import Cults3DProvider

    monkeypatch.setattr(config, "CULTS_USER", "")
    assert not Cults3DProvider().enabled
    monkeypatch.setattr(config, "CULTS_USER", "u")
    monkeypatch.setattr(config, "CULTS_KEY", "k")
    assert Cults3DProvider().enabled
