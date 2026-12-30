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
