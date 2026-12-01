import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


BUILDBOX = Path(__file__).resolve().parent
SHAREDCORE = Path("Build/Intermediates.noindex/ArchiveIntermediates/Release/IntermediateBuildFilesPath/SharedCore.build/Release/SharedCore-product-t.build/Objects-normal")


class ArchiveLinkRecordTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.project = self.root / "checkout"
        (self.project / "buildbox").mkdir(parents=True)
        (self.project / "scripts").mkdir()
        script = (BUILDBOX / "archive-release.sh").read_text().replace("$HOME", "$TEST_HOME")
        (self.project / "buildbox/archive-release.sh").write_text(script)
        shutil.copyfile(BUILDBOX / "cache-paths.sh", self.project / "buildbox/cache-paths.sh")
        (self.project / "scripts/time-step.sh").write_text('printf "%s\\n" "$@" > "$TEST_ARCHIVE_ARGUMENTS"\nexit 77\n')
        self.cache = self.root / "cache"
        self.default = self.cache / "Release/DerivedData"
        self.legacy = self.root / "home/Library/Developer/Xcode/DerivedData/Telegram-Mac-fixture"
        self.arguments = self.root / "archive-arguments"
        self.env = {key: value for key, value in os.environ.items() if not key.startswith("TELEGRAM_")}
        self.env.update(CI="true", TELEGRAM_CACHE_ROOT=str(self.cache), TEST_HOME=str(self.root / "home"),
                        TEST_ARCHIVE_ARGUMENTS=str(self.arguments))

    def binary(self, derived_data, arch, record=None, record_time=101):
        binary = derived_data / SHAREDCORE / arch / "Binary/SharedCore"
        binary.parent.mkdir(parents=True)
        binary.write_bytes(b"binary")
        os.utime(binary, (100, 100))
        if record:
            link_record = binary.with_name(binary.name + record)
            link_record.write_bytes(b"directory\0prelink-ld.sh\0-target\0")
            os.utime(link_record, (record_time, record_time))
        return binary

    def archive(self, **environment):
        result = subprocess.run(
            ["bash", "buildbox/archive-release.sh", str(self.root / "archive.log"), "BETA",
             str(self.root / "output/Telegram.xcarchive"), str(self.root / "exports")],
            cwd=self.project, env=dict(self.env, **environment), text=True, capture_output=True,
        )
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("Archiving (archive)", result.stdout)
        arguments = self.arguments.read_text().splitlines()
        self.assertEqual(arguments[:3], ["archive", "xcodebuild", "archive"])
        return arguments

    def test_configured_cache_removes_only_missing_or_stale_records(self):
        configured = self.root / "selected cache with spaces"
        missing = self.binary(configured, "arm64")
        stale = self.binary(configured, "x86_64", ".link-record", record_time=99)
        legacy = self.binary(configured, "old-record", ".link-command")
        current = self.binary(configured, "current", ".link-record")
        equal = self.binary(configured, "equal", ".link-record", record_time=100)
        unused_default = self.binary(self.default, "arm64")
        unused_legacy = self.binary(self.legacy, "arm64")
        arguments = self.archive(TELEGRAM_DERIVED_DATA_PATH=str(configured))
        self.assertEqual(arguments[arguments.index("-derivedDataPath") + 1], str(configured))
        for binary in (missing, stale, legacy):
            self.assertFalse(binary.exists(), str(binary))
        for binary in (current, equal, unused_default, unused_legacy):
            self.assertTrue(binary.exists(), str(binary))

    def test_unset_path_repairs_default_cache_and_legacy_xcode_location(self):
        default_missing = self.binary(self.default, "arm64")
        default_current = self.binary(self.default, "x86_64", ".link-record")
        legacy_stale = self.binary(self.legacy, "arm64", ".link-record", record_time=99)
        legacy_current = self.binary(self.legacy, "x86_64", ".link-record")
        arguments = self.archive()
        self.assertEqual(arguments[arguments.index("-derivedDataPath") + 1], str(self.default))
        self.assertFalse(default_missing.exists())
        self.assertFalse(legacy_stale.exists())
        self.assertTrue(default_current.exists())
        self.assertTrue(legacy_current.exists())

    def test_empty_cache_and_unmatched_default_glob_do_not_block_archive(self):
        self.archive()


if __name__ == "__main__":
    unittest.main()
