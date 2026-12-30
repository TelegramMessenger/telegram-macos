"""Exercise the API generator cache with a real, local two-revision Swift package."""
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import files
import stage


class GeneratorFixture:
    def __init__(self, root):
        self.root = Path(root)
        self.repository = self.root / "ios"
        self.repository.mkdir()
        self.sub = self.repository / "submodules"
        self.scheme = self.sub / "TelegramApi/swift_scheme.tl"
        self.package = self.repository / "build-system/SwiftTL"
        self.source = self.package / "Sources/SwiftTL/main.swift"
        self.companion = self.sub / "TelegramApi/Sources/DeserializeFunctionResponse.swift"
        self.git("init", "--quiet")
        self.git("config", "core.autocrlf", "false")
        self.put(self.package / "Package.swift", """// swift-tools-version:5.5
import PackageDescription
let package = Package(name: "SwiftTL", targets: [.executableTarget(name: "SwiftTL")])
""")
        self.put(self.scheme, "a = A;\n")
        self.old = self.revision("old")
        self.new = self.revision("new")
        self.broken = self.revision("bad", broken=True)

    @staticmethod
    def put(path, content):
        path.parent.mkdir(parents=True, exist_ok=True)
        files.write(path, content)

    def git(self, *args):
        return subprocess.run(
            ["git", "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
             "-c", "commit.gpgsign=false", *args], cwd=self.repository, check=True,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        ).stdout.strip()

    def revision(self, marker, broken=False):
        program = f'''import Foundation
let schema = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let output = URL(fileURLWithPath: CommandLine.arguments[2]).appendingPathComponent("Api.swift")
try ("// {marker} " + schema).write(to: output, atomically: true, encoding: .utf8)
if schema.hasPrefix("invalid") {{
    FileHandle.standardError.write(Data("invalid schema".utf8))
    exit(2)
}}
'''
        if broken:
            program += "\nthis is not valid Swift\n"
        self.put(self.source, program)
        self.put(self.companion, f'let fixtureRevision = "{marker}"\n')
        self.git("add", "build-system/SwiftTL", "submodules/TelegramApi/Sources")
        self.git("commit", "--quiet", "--no-gpg-sign", "-m", marker)
        return self.git("rev-parse", "HEAD")

    def generate(self, revision, cache, module=stage):
        cache.mkdir(exist_ok=True)
        with patch.object(module, "IOS", self.repository), patch.object(module, "SUB", self.sub), \
             patch.object(module, "GENERATOR_REVISION", revision), \
             patch.object(module, "run", wraps=module.run) as runner, \
             patch.object(module.files, "unpack", wraps=module.files.unpack) as unpack:
            output, companion = module.generated_api(cache)
        calls = [call.args for call in runner.call_args_list]
        self.program = next((call[0] for call in calls if call[0] != "swift"), None)
        counts = {
            "archive": unpack.call_count,
            "show": sum(call[0] == "swift" and "--show-bin-path" in call for call in calls),
            "build": sum(call[0] == "swift" and "--show-bin-path" not in call for call in calls),
            "generate": sum(call[0] != "swift" for call in calls),
        }
        return files.read(output / "Api.swift"), files.read(companion), counts


@unittest.skipUnless(shutil.which("swift") and shutil.which("git"), "needs the real Swift compiler and local Git")
class GeneratorRevisionTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.fixture = GeneratorFixture(Path(scratch.name))
        self.cache = self.fixture.root / "cache"

    def generate(self, pin):
        return self.fixture.generate(pin, self.cache)

    def assert_revision(self, result, marker, schema="a = A;\n"):
        self.assertEqual(result[0], f"// {marker} " + schema)
        self.assertEqual(result[1], f'let fixtureRevision = "{marker}"\n')

    def test_changed_pin_rebuilds_generator_and_api(self):
        before = self.generate(self.fixture.old)
        self.assert_revision(before, "old")
        self.assertEqual(before[2], {"archive": 1, "show": 1, "build": 1, "generate": 1})
        after = self.generate(self.fixture.new)
        self.assert_revision(after, "new")
        self.assertEqual(after[2], {"archive": 1, "show": 1, "build": 1, "generate": 1})

    def test_restored_program_from_an_older_pin_is_rebuilt_before_regeneration(self):
        self.assert_revision(self.generate(self.fixture.old), "old")
        previous = self.fixture.root / "previous"
        shutil.copy2(self.fixture.program, previous)
        self.assert_revision(self.generate(self.fixture.new), "new")
        program = self.fixture.program
        built = program.stat()
        previous.replace(program)
        os.utime(program, ns=(built.st_atime_ns, built.st_mtime_ns))

        warm = self.generate(self.fixture.new)
        self.assert_revision(warm, "new")
        self.assertEqual(warm[2], {"archive": 0, "show": 0, "build": 0, "generate": 0})
        self.fixture.put(self.fixture.scheme, "b = B;\n")
        repaired = self.generate(self.fixture.new)
        self.assert_revision(repaired, "new", "b = B;\n")
        self.assertEqual(repaired[2], {"archive": 0, "show": 1, "build": 1, "generate": 1})
        self.assert_revision(self.generate(self.fixture.new), "new", "b = B;\n")

    def test_unchanged_pin_reuses_and_changed_scheme_regenerates(self):
        self.assert_revision(self.generate(self.fixture.old), "old")
        api = self.cache / "api/Api.swift"
        before_time = api.stat().st_mtime_ns
        warm = self.generate(self.fixture.old)
        self.assert_revision(warm, "old")
        self.assertEqual(warm[2], {"archive": 0, "show": 0, "build": 0, "generate": 0})
        self.assertEqual(api.stat().st_mtime_ns, before_time)
        self.fixture.put(self.fixture.scheme, "b = B;\n")
        changed = self.generate(self.fixture.old)
        self.assert_revision(changed, "old", "b = B;\n")
        self.assertEqual(changed[2], {"archive": 0, "show": 1, "build": 0, "generate": 1})
        control = self.generate(self.fixture.old)
        self.assert_revision(control, "old", "b = B;\n")
        self.assertEqual(control[2], {"archive": 0, "show": 0, "build": 0, "generate": 0})

    def test_legacy_and_damaged_companions_are_restored_without_regenerating(self):
        pin = self.fixture.old
        self.assert_revision(self.generate(pin), "old")
        revision = self.cache / "generator/revision.stamp"
        companion = self.cache / "generator/submodules/TelegramApi/Sources/DeserializeFunctionResponse.swift"
        stamp = (self.cache / "api.stamp").read_bytes()
        other_revision = self.fixture.companion.read_bytes()
        self.assertEqual(len(other_revision), companion.stat().st_size)
        for legacy, data in ((True, other_revision), (False, other_revision), (False, b""), (False, None)):
            with self.subTest(legacy=legacy, data=data):
                if legacy:
                    files.write(revision, pin)
                if data is None:
                    companion.unlink()
                else:
                    before = companion.stat()
                    companion.write_bytes(data)
                    os.utime(companion, ns=(before.st_atime_ns, before.st_mtime_ns))
                result = self.generate(pin)
                self.assert_revision(result, "old")
                self.assertEqual(result[2], {"archive": 0, "show": 0, "build": 0, "generate": 0})
                self.assertEqual((self.cache / "api.stamp").read_bytes(), stamp)
                with patch.object(files, "git", side_effect=AssertionError):
                    self.assert_revision(self.generate(pin), "old")

    def test_failed_companion_lookup_does_not_stamp_the_wrong_source(self):
        pin = self.fixture.old
        self.generate(pin)
        revision = self.cache / "generator/revision.stamp"
        files.write(revision, pin)
        companion = self.cache / "generator/submodules/TelegramApi/Sources/DeserializeFunctionResponse.swift"
        companion.write_bytes(b"partial")
        with patch.object(files, "git", side_effect=subprocess.CalledProcessError(1, "git")), self.assertRaises(SystemExit):
            self.generate(pin)
        self.assertEqual(revision.read_bytes(), pin.encode())
        self.assert_revision(self.generate(pin), "old")

    def test_missing_generator_manifest_is_restored_when_the_api_needs_regenerating(self):
        self.assert_revision(self.generate(self.fixture.old), "old")
        package = self.cache / "generator/build-system/SwiftTL/Package.swift"
        package.unlink()
        self.assertEqual(self.generate(self.fixture.old)[2], {"archive": 0, "show": 0, "build": 0, "generate": 0})
        self.assertFalse(package.exists())

        self.fixture.put(self.fixture.scheme, "b = B;\n")
        repaired = self.generate(self.fixture.old)
        self.assert_revision(repaired, "old", "b = B;\n")
        self.assertTrue(package.is_file())
        self.assertEqual(repaired[2], {"archive": 1, "show": 1, "build": 1, "generate": 1})
        self.assertEqual(self.generate(self.fixture.old)[2], {"archive": 0, "show": 0, "build": 0, "generate": 0})

    def test_legacy_unstamped_cache_is_not_trusted(self):
        self.assert_revision(self.generate(self.fixture.old), "old")
        (self.cache / "generator/revision.stamp").unlink(missing_ok=True)
        result = self.generate(self.fixture.new)
        self.assert_revision(result, "new")
        self.assertEqual(result[2], {"archive": 1, "show": 1, "build": 1, "generate": 1})

    def test_failed_archive_never_returns_stale_api(self):
        self.assert_revision(self.generate(self.fixture.old), "old")
        stamp = (self.cache / "api.stamp").read_bytes()
        with self.assertRaisesRegex(SystemExit, "the pure-Swift generator is missing"):
            self.generate("0" * 40)
        self.assertFalse((self.cache / "generator/revision.stamp").exists())
        self.assertEqual((self.cache / "api.stamp").read_bytes(), stamp)
        self.assert_revision(self.generate(self.fixture.new), "new")

    def test_failed_build_never_stamps_or_returns_stale_api(self):
        self.assert_revision(self.generate(self.fixture.old), "old")
        stamp = (self.cache / "api.stamp").read_bytes()
        with self.assertRaises(subprocess.CalledProcessError):
            self.generate(self.fixture.broken)
        self.assertFalse((self.cache / "generator/revision.stamp").exists())
        self.assertEqual((self.cache / "api.stamp").read_bytes(), stamp)
        self.assert_revision(self.generate(self.fixture.new), "new")

    def test_failed_generation_keeps_previous_api_and_stamp(self):
        pin = self.fixture.old
        self.assert_revision(self.generate(pin), "old")
        source = self.cache / "api/Api.swift"
        stamp = self.cache / "api.stamp"
        previous_source = source.read_bytes()
        previous_stamp = stamp.read_bytes()

        self.fixture.put(self.fixture.scheme, "invalid\n")
        with self.assertRaises(subprocess.CalledProcessError) as failure:
            self.generate(pin)
        self.assertEqual(failure.exception.returncode, 2)
        self.assertEqual(source.read_bytes(), previous_source)
        self.assertEqual(stamp.read_bytes(), previous_stamp)

        self.fixture.put(self.fixture.scheme, "a = A;\n")
        restored = self.generate(pin)
        self.assert_revision(restored, "old")
        self.assertEqual(restored[2], {"archive": 0, "show": 0, "build": 0, "generate": 0})

        self.fixture.put(self.fixture.scheme, "b = B;\n")
        self.assert_revision(self.generate(pin), "old", "b = B;\n")


if __name__ == "__main__":
    unittest.main()
