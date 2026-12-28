import json
import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import library_inventory


class LibraryInventoryTests(unittest.TestCase):
    def _write_catalog(self, root):
        catalog_path = root / library_inventory.CATALOG_PATH
        catalog_path.parent.mkdir(parents=True, exist_ok=True)
        catalog_path.write_text(json.dumps([
            {
                "name": "audioPlayer",
                "functions": [
                    {"name": "play", "kind": "action"},
                    {"name": "next", "kind": "action"},
                    {"name": "playback", "kind": "source"},
                ],
            }
        ]), encoding="utf-8")

    def test_discovers_bound_library_without_legacy_filename(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            sources = root / "packages" / "ToyUI" / "Sources" / "ToyUI"
            sources.mkdir(parents=True)
            tests = root / "packages" / "ToyUI" / "Tests" / "ToyUITests"
            tests.mkdir(parents=True)

            session = sources / "ToySession.swift"
            session.write_text("final class ToySession: LoomBoundLibrary {}\n", encoding="utf-8")

            legacy = sources / "LegacyLoomLibrary.swift"
            legacy.write_text("final class LegacyLoomLibrary: LoomBoundLibrary {}\n", encoding="utf-8")

            unrelated = sources / "Unrelated.swift"
            unrelated.write_text(
                "// final class Fake: LoomBoundLibrary {}\n"
                'let text = "final class Quoted: LoomBoundLibrary {}"\n',
                encoding="utf-8",
            )

            test_file = tests / "ToySessionTests.swift"
            test_file.write_text("final class TestSession: LoomBoundLibrary {}\n", encoding="utf-8")

            found = [str(p.relative_to(root)) for p in library_inventory.libraries(root)]
            self.assertEqual(found, [
                "packages/ToyUI/Sources/ToyUI/LegacyLoomLibrary.swift",
                "packages/ToyUI/Sources/ToyUI/ToySession.swift",
            ])

    def test_inventory_includes_typed_action_bindings(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            self._write_catalog(root)
            lib_file = root / "packages" / "ToyUI" / "Sources" / "ToyUI" / "AudioLoomLibrary.swift"
            lib_file.parent.mkdir(parents=True)
            lib_file.write_text(
                'func wire(_ libraries: LoomLibraries) {\n'
                '    let bind = libraries.bind\n'
                '    bind.audioPlayer.play { _ in }\n'
                '    bind.audioPlayer.next { _ in }\n'
                '    // bind.audioPlayer.playback { _ in }\n'
                '    let fake = "bind.audioPlayer.playback"\n'
                '    let b = libraries.bind\n'
                '    b.audioPlayer.next { _ in }\n'
                '    registry.implementAction("audioPlayer.play") { _ in }\n'
                '    // registry.implementAction("audioPlayer.playback") { _ in }\n'
                '}\n',
                encoding="utf-8",
            )

            catalog = library_inventory.load_catalog(root)
            entry = library_inventory.scan(lib_file, catalog=catalog, root=root)
            self.assertEqual(entry["functions"], [
                ("Action", "audioPlayer.play"),
                ("Action", "audioPlayer.next"),
            ])


if __name__ == "__main__":
    unittest.main()
