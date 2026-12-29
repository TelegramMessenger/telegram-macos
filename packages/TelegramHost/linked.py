import json
import os
import subprocess
from pathlib import Path
from threading import Lock


def header_files(folder, resources):
    pending = [folder]
    while pending:
        with os.scandir(pending.pop()) as entries:
            for entry in entries:
                if entry.name in (".git", ".build", "__pycache__") or (resources and Path(entry.path) in resources):
                    continue
                if entry.is_dir(follow_symlinks=False):
                    pending.append(entry.path)
                elif entry.name.lower().endswith((".h", ".hh", ".hpp", ".hxx")) and not entry.is_dir():
                    yield Path(entry.path).relative_to(folder).as_posix()


class LinkedSources:
    def __init__(self, describe=None, *, bundles=None):
        self.packages = {}
        self.headers = {}
        self.manifests = {}
        self.locks = {}
        self.bundles = bundles
        self.describe = describe or self.ask

    @staticmethod
    def ask(folder):
        answer = subprocess.run(["swift", "package", "--manifest-cache", "none", "describe", "--type", "json"], cwd=folder, check=True, stdout=subprocess.PIPE, encoding="utf-8").stdout
        return json.loads(answer)

    @staticmethod
    def dump(folder, environment):
        answer = subprocess.run(["swift", "package", "--manifest-cache", "none", "dump-package"], cwd=folder,
                                env=environment, check=True, stdout=subprocess.PIPE, encoding="utf-8").stdout
        return json.loads(answer)

    def evaluated_manifest(self, folder, environment):
        with self.locks.setdefault(folder, Lock()):
            if folder not in self.manifests:
                try:
                    self.manifests[folder] = self.dump(folder, environment)
                except (OSError, ValueError, subprocess.CalledProcessError):
                    self.manifests[folder] = None
            return self.manifests[folder]

    def _package(self, folder):
        with self.locks.setdefault(folder, Lock()):
            if folder not in self.packages:
                self.packages[folder] = self.describe(folder)
            return self.packages[folder]

    def package(self, folder):
        return self._package(Path(folder).resolve())

    def _provider(self, folder, product, resolved):
        dependencies = self._package(folder)["dependencies"]
        for dependency in sorted(dependencies, key=lambda one: one["identity"].lower() != product.lower()):
            if dependency["type"] != "fileSystem":
                raise LookupError(f"{dependency['identity']} is not a folder")
            path = dependency["path"]
            if path not in resolved:
                resolved[path] = Path(path).resolve()
            other = resolved[path]
            for made in self._package(other)["products"]:
                if made["name"] == product:
                    return other, made["targets"]
        raise LookupError(f"Nobody makes {product} for {folder}")

    def provider(self, folder, product):
        return self._provider(Path(folder).resolve(), product, {})

    def of(self, folder, product, *, fingerprint_sources=False):
        folder = Path(folder).resolve()
        roots = next((made["targets"] for made in self._package(folder)["products"] if made["name"] == product), [product])
        wanted, seen = [(folder, name) for name in roots], set()
        targets, indices, providers, resolved = [], {}, {}, {}
        while wanted:
            place = wanted.pop()
            if place in seen:
                continue
            seen.add(place)
            here, name = place
            index = indices.get(here)
            if index is None:
                index = {entry["name"]: entry for entry in self._package(here)["targets"]}
                indices[here] = index
            target = index.get(name)
            if target is None:
                raise LookupError(f"{here} has no target {name}")
            targets.append((here, target))
            wanted += [(here, other) for other in target.get("target_dependencies", [])]
            for other in target.get("product_dependencies", []):
                found = providers.get((here, other))
                if found is None:
                    found = self._provider(here, other, resolved)
                    providers[(here, other)] = found
                where, names = found
                wanted += [(where, name) for name in names]
        manifests = {here / "Package.swift" for here, _ in seen}
        plugins = {target["name"] for _, target in targets if target.get("type") == "plugin"}
        plugins.update(product["name"] for here in {here for here, _ in targets} for product in self._package(here)["products"] if "plugin" in product.get("type", {}))
        if self.bundles is not None:
            for here, target in targets:
                if target.get("resources") or plugins.intersection([*target.get("target_dependencies", []), *target.get("product_dependencies", [])]):
                    self.bundles.add(self._package(here)["name"] + "_" + target["name"])
        folders, resources, swift, other = {}, set(), {}, set()
        for here, target in targets:
            path = here / target["path"]
            if target.get("module_type") == "SwiftTarget" and target.get("type") in ("library", "executable", "test") and target.get("sources"):
                swift.setdefault(path, []).append((here, target["name"]))
            else:
                other.add(path)
            sources = folders.setdefault(path, set())
            sources.update(name.replace(os.sep, "/") for name in target.get("sources", []))
            assets = {here / resource["path"] for resource in target.get("resources", [])}
            resources.update(assets)
            if target.get("module_type") == "ClangTarget":
                key = here, target["name"]
                with self.locks.setdefault(here, Lock()):
                    if key not in self.headers:
                        self.headers[key] = tuple(header_files(path, assets))
                    sources.update(self.headers[key])
        result = sorted(manifests), {path: frozenset(names) for path, names in folders.items()}, resources
        if not fingerprint_sources:
            return result
        # A compiler-listed Swift target has an authoritative source list. Build
        # tools and macros may additionally read files that are not in that list.
        if any(target.get("type") in ("plugin", "macro") or target.get("module_type") in ("PluginTarget", "MacroTarget")
               or target.get("plugin_usages") or plugins.intersection([*target.get("target_dependencies", []), *target.get("product_dependencies", [])])
               for _, target in targets):
            swift.clear()
        return (*result, {path: names for path, names in swift.items() if path not in other})
