from .base import ModelFile, ModelProvider, ModelSummary
from .printables import PrintablesProvider
from .cults3d import Cults3DProvider
from .makerworld import MakerWorldProvider
from .myminifactory import MyMiniFactoryProvider
from .thingiverse import ThingiverseProvider


def all_providers() -> dict[str, ModelProvider]:
    providers = [PrintablesProvider(), MakerWorldProvider(), ThingiverseProvider(), MyMiniFactoryProvider(), Cults3DProvider()]
    return {p.name: p for p in providers if p.enabled}


__all__ = ["ModelFile", "ModelProvider", "ModelSummary", "all_providers"]
