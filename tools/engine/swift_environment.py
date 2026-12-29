import os
import sys
import tempfile
from collections.abc import Iterator, Mapping
from contextlib import contextmanager
from pathlib import Path


@contextmanager
def swift_environment(
    executable: str | os.PathLike[str], environment: Mapping[str, str] | None, *, linux: bool
) -> Iterator[Mapping[str, str] | None]:
    inherited = os.environ if environment is None else environment
    temp = inherited.get("TMPDIR")
    if not linux or Path(executable).name not in ("swift", "swiftc") or not temp or temp.isascii():
        yield environment
        return

    # The Linux Swift driver can trap while creating a temporary file in a non-ASCII path.
    for parent in ("/tmp", "/var/tmp"):
        try:
            directory = tempfile.TemporaryDirectory(prefix="telegram-swift-", dir=parent)
        except OSError:
            continue
        with directory as scratch:
            yield dict(inherited, TMPDIR=scratch)
        return
    sys.exit("Swift needs an ASCII temporary directory, but neither /tmp nor /var/tmp is available")
