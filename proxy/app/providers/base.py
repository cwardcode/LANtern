from abc import ABC, abstractmethod

from pydantic import BaseModel


class ProviderUnsupported(RuntimeError):
    """The provider does not expose this operation to this integration."""


class ModelSummary(BaseModel):
    provider: str
    id: str
    title: str
    author: str | None = None
    thumbnail: str | None = None
    url: str | None = None
    likes: int = 0
    nsfw: bool = False


class ModelFile(BaseModel):
    id: str
    name: str
    size: int | None = None
    kind: str  # "stl", "3mf", "gcode.3mf", "step", "other"


def classify(name: str) -> str:
    n = name.lower()
    if n.endswith(".gcode.3mf"):
        return "gcode.3mf"
    for ext in ("3mf", "stl", "step", "stp", "obj"):
        if n.endswith("." + ext):
            return ext
    return "other"


class ModelProvider(ABC):
    name: str
    enabled: bool = True

    @abstractmethod
    async def search(self, query: str, page: int = 1, sort: str = "relevant", nsfw: bool = False) -> list[ModelSummary]:
        """Search (or browse when query is empty). sort: relevant | popular | newest."""


    @abstractmethod
    async def files(self, model_id: str) -> list[ModelFile]: ...

    @abstractmethod
    async def download_url(self, model_id: str, file_id: str) -> str:
        """Return a direct, time-limited URL for the file."""
