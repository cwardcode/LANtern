import pytest

from app import config


@pytest.fixture(autouse=True)
def local_test_defaults(monkeypatch):
    monkeypatch.setattr(config, "ALLOW_UNAUTHENTICATED", True)
    monkeypatch.setattr(config, "PRINTER_TARGETS", ["printer", "127.0.0.1", "1.2.3.4"])
