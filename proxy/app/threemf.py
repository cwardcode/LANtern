import zipfile
from pathlib import Path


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
