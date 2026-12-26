import json
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path


class LinkedSources:
    def __init__(self, describe=None, *, bundles=None):
        self.packages = {}
        self.bundles = bundles
        self.describe = describe or self.ask

    @staticmethod
    def ask(folder):
        answer = subprocess.run(["swift", "package", "--manifest-cache", "none", "describe", "--type", "json"], cwd=folder, check=True, stdout=subprocess.PIPE, encoding="utf-8").stdout
        return json.loads(answer)

    def ask_together(self, folders):
        folders = [Path(folder).resolve() for folder in folders]
        with ThreadPoolExecutor() as pool:
            for folder, answer in zip(folders, pool.map(self.answer, folders)):
                if answer:
                    self.packages[folder] = answer

    def answer(self, folder):
        try:
            return self.describe(folder)
        except (OSError, ValueError, subprocess.CalledProcessError):
            return None

    def package(self, folder):
        folder = Path(folder).resolve()
        if folder not in self.packages:
            self.packages[folder] = self.describe(folder)
        return self.packages[folder]

    def provider(self, folder, product):
        dependencies = self.package(folder)["dependencies"]
        for dependency in sorted(dependencies, key=lambda one: one["identity"].lower() != product.lower()):
            if dependency["type"] != "fileSystem":
                raise LookupError(f"{dependency['identity']} is not a folder")
            other = Path(dependency["path"]).resolve()
            for made in self.package(other)["products"]:
                if made["name"] == product:
                    return other, made["targets"]
        raise LookupError(f"Nobody makes {product} for {folder}")

    def of(self, folder, product):
        folder = Path(folder).resolve()
        targets = next((made["targets"] for made in self.package(folder)["products"] if made["name"] == product), [product])
        wanted, seen = [(folder, name) for name in targets], set()
        while wanted:
            place = wanted.pop()
            if place in seen:
                continue
            seen.add(place)
            here, name = place
            target = next((target for target in self.package(here)["targets"] if target["name"] == name), None)
            if target is None:
                raise LookupError(f"{here} has no target {name}")
            wanted += [(here, other) for other in target.get("target_dependencies", [])]
            for other in target.get("product_dependencies", []):
                where, names = self.provider(here, other)
                wanted += [(where, name) for name in names]
        manifests = {here / "Package.swift" for here, _ in seen}
        targets = [(here, next(target for target in self.package(here)["targets"] if target["name"] == name)) for here, name in seen]
        if self.bundles is not None:
            plugins = {target["name"] for _, target in targets if target.get("type") == "plugin"}
            plugins.update(product["name"] for here in {here for here, _ in targets} for product in self.package(here)["products"] if "plugin" in product.get("type", {}))
            for here, target in targets:
                if target.get("resources") or plugins.intersection([*target.get("target_dependencies", []), *target.get("product_dependencies", [])]):
                    self.bundles.add(self.package(here)["name"] + "_" + target["name"])
        folders = {}
        for here, target in targets:
            sources = folders.setdefault(here / target["path"], set())
            sources.update(Path(name).as_posix() for name in target.get("sources", []))
        resources = {here / resource["path"] for here, target in targets for resource in target.get("resources", [])}
        return sorted(manifests), {path: frozenset(names) for path, names in folders.items()}, resources
