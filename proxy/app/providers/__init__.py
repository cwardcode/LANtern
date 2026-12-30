from .base import ModelFile, ModelProvider, ModelSummary
from .printables import PrintablesProvider
from .cults3d import Cults3DProvider
from .myminifactory import MyMiniFactoryProvider
from .thingiverse import ThingiverseProvider


def all_providers() -> dict[str, ModelProvider]:
    providers = [PrintablesProvider(), ThingiverseProvider(), MyMiniFactoryProvider(), Cults3DProvider()]
    return {p.name: p for p in providers if p.enabled}


__all__ = ["ModelFile", "ModelProvider", "ModelSummary", "all_providers"]
