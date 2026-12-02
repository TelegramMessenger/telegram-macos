from functools import lru_cache
from pathlib import Path

from l10n_catalog import Catalog, ENGLISH_CATALOG


@lru_cache(maxsize=4)
def load(root):
    catalog = Catalog.load(Path(root) / ENGLISH_CATALOG)
    return {entry.legacy: entry.key for entry in catalog.entries.values()} | {
        f"L.{entry.typed}": entry.key for entry in catalog.entries.values()
    }
