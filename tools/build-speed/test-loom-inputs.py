"""Run with python3 tools/build-speed/test-loom-inputs.py in a configured checkout."""

import json
from pathlib import Path
import subprocess
import tempfile
import unittest


class LoomInputs(unittest.TestCase):
    def test_shared_import(self):
        with tempfile.TemporaryDirectory() as work:
            package = Path(work) / "Fixture"
            target = package / "Sources/Fixture"
            loom = target / "Loom"
            shared = loom / "shared"
            shared.mkdir(parents=True)
            telegram = Path(__file__).resolve().parents[2] / "packages/LoomTelegram"
            (package / "Package.swift").write_text(f"""// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Fixture", dependencies: [
    .package(name: "LoomTelegram", path: {json.dumps(telegram.as_posix(), ensure_ascii=False)})
], targets: [.target(name: "Fixture", exclude: ["Loom"], plugins: [
    .plugin(name: "LoomScreensPlugin", package: "LoomTelegram")
])])
""", encoding="utf-8")
            (target / "Fixture.swift").write_text("import Foundation\nlet resources = Bundle.module\n")
            for name in ("a", "b"):
                (loom / f"{name}.loom").write_text(
                    'title ""\nimport "./shared/outer.loom"\n\n'
                    f'Label(text: outerText("{name}"), role: .headline)\n')
            (shared / "outer.loom").write_text(
                'import "./inner.loom"\nfunc outerText(value) = innerText(value)\n')
            inner = shared / "inner.loom"

            def build(value):
                inner.write_text(f'func innerText(value) = value + "{value}"\n')
                subprocess.run(["swift", "build"], cwd=package, check=True)
                folders = [p for p in (package / ".build").rglob("Loom")
                           if p.parent.name in ("Fixture_Fixture.bundle", "Fixture_Fixture.resources")]
                self.assertEqual(len(folders), 1)
                output = folders[0]
                self.assertEqual((output / "shared/inner.loom").read_bytes(), inner.read_bytes())
                return [(output / f"{name}.loomb").read_bytes() for name in ("a", "b")]

            before = build("one")
            after = build("two")
            for old, new in zip(before, after):
                self.assertNotEqual(old, new)
            self.assertEqual(build("one"), before)


if __name__ == "__main__":
    unittest.main()
