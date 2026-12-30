from abc import ABC, abstractmethod

from pydantic import BaseModel


class ModelSummary(BaseModel):
    provider: str
    id: str
    title: str
    author: str | None = None
    thumbnail: str | None = None
    url: str | None = None
    likes: int = 0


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
    async def search(self, query: str, page: int = 1) -> list[ModelSummary]: ...

    @abstractmethod
    async def files(self, model_id: str) -> list[ModelFile]: ...

    @abstractmethod
    async def download_url(self, model_id: str, file_id: str) -> str:
        """Return a direct, time-limited URL for the file."""
