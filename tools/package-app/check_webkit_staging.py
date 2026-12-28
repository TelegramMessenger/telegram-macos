"""Адресная проверка Linux staging с loom-webkit из предыдущего Release."""

import argparse
import os
import shutil
import tempfile
from pathlib import Path

from package import SYSTEM, copy_links, load


def executable_elf(path):
    if not os.access(path, os.X_OK):
        raise SystemExit(f"Ожидался исполняемый файл: {path}")
    binary = path.read_bytes()
    if not binary.startswith(b"\x7fELF"):
        raise SystemExit(f"Ожидался ELF: {path}")
    return binary


def check(previous, jobs):
    host = Path(__file__).resolve().parents[2] / "packages/TelegramHost"
    build = load(host / "build.py")
    old_binary = executable_elf(previous)
    with tempfile.TemporaryDirectory() as temporary:
        root = Path(temporary)
        products = root / ".build/release"
        products.mkdir(parents=True)
        helper = products / "loom-webkit"
        build.build_webkit(products, jobs)
        new_binary = executable_elf(helper)
        if old_binary == new_binary:
            raise SystemExit("Нужен loom-webkit из другой сборки Release")
        helper.unlink()
        shutil.copy2(previous, helper)
        with helper.open("rb") as opened:
            build.build_webkit(products, jobs)
            if opened.read() != old_binary:
                raise SystemExit("Открытый старый ELF изменился при размещении")
        output = root / "package"
        output.mkdir()
        copy_links(products, root / ".build", output)
        packed = output / helper.name
        if not packed.is_file() or packed.is_symlink() or executable_elf(packed) != new_binary:
            raise SystemExit("Упаковка не получила свежий loom-webkit")
    print("Старый ELF заменён, упаковщик получил свежий loom-webkit")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("previous_helper", type=Path)
    parser.add_argument("--jobs", type=int, default=2)
    options = parser.parse_args()
    if SYSTEM != "Linux":
        parser.error("Проверка предназначена для Linux")
    if options.jobs < 1:
        parser.error("--jobs должен быть положительным числом")
    check(options.previous_helper.resolve(), options.jobs)
