import sys
import hashlib
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest


BUILDBOX = Path(__file__).resolve().parent
ARCHIVE_INTERMEDIATES = Path("Build/Intermediates.noindex/ArchiveIntermediates/Release")
SHAREDCORE = ARCHIVE_INTERMEDIATES / "IntermediateBuildFilesPath/SharedCore.build/Release/SharedCore-product-t.build/Objects-normal"


class ArchiveLinkRecordTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.project = self.root / "checkout"
        (self.project / "buildbox").mkdir(parents=True)
        (self.project / "scripts").mkdir()
        self.loom_manifest = self.project / "packages/Loom/Package.swift"
        self.loom_manifest.parent.mkdir(parents=True)
        self.loom_manifest.write_text('let packageName = "Loom"\n')
        self.prelink_wrapper = self.project / "buildbox/prelink-ld.sh"
        shutil.copyfile(BUILDBOX / "prelink-ld.sh", self.prelink_wrapper)
        script = (BUILDBOX / "archive-release.sh").read_text().replace("$HOME", "$TEST_HOME")
        (self.project / "buildbox/archive-release.sh").write_text(script)
        shutil.copyfile(BUILDBOX / "cache-paths.sh", self.project / "buildbox/cache-paths.sh")
        (self.project / "scripts/time-step.sh").write_text(
            'printf "%s\\n" "$@" > "$TEST_ARCHIVE_ARGUMENTS"\n[ "$1" = archive ] && [ -n "${TEST_INSTALL_SUCCEEDS:-}" ] && exit 0\nexit 77\n')
        self.cache = self.root / "cache"
        self.default = self.cache / "Release/DerivedData"
        self.legacy = self.root / "home/Library/Developer/Xcode/DerivedData/Telegram-Mac-fixture"
        self.arguments = self.root / "archive-arguments"
        self.env = {key: value for key, value in os.environ.items() if not key.startswith("TELEGRAM_")}
        self.env.update(CI="true", TELEGRAM_CACHE_ROOT=str(self.cache), TEST_HOME=str(self.root / "home"),
                        TEST_ARCHIVE_ARGUMENTS=str(self.arguments))

    def stamp_archive(self, derived_data):
        stamp = derived_data / ARCHIVE_INTERMEDIATES / ".untracked-inputs.sha256"
        stamp.parent.mkdir(parents=True, exist_ok=True)
        stamp.write_text(hashlib.sha256(self.loom_manifest.read_bytes() + self.prelink_wrapper.read_bytes()).hexdigest() + "\n")

    def binary(self, derived_data, arch, record=None, record_time=101):
        self.stamp_archive(derived_data)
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
        self.assertEqual(arguments[:2], ["archive", "env"])
        arguments = arguments[:1] + arguments[arguments.index("xcodebuild"):]
        self.assertEqual(arguments[:3], ["archive", "xcodebuild", "install"])
        self.assertNotIn("-archivePath", arguments)
        self.assertEqual(arguments[arguments.index("-destination") + 1], "generic/platform=macOS")
        derived_data = arguments[arguments.index("-derivedDataPath") + 1]
        self.assertIn("DSTROOT=" + derived_data + "/Build/Intermediates.noindex/ArchiveIntermediates/Release/InstallationBuildProductsLocation", arguments)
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

    def test_untracked_inputs_refresh_only_the_release_archive(self):
        archive = self.default / ARCHIVE_INTERMEDIATES
        stale_module = archive / "BuildProductsPath/Release/LoomGeometry.swiftmodule/arm64-apple-macos.swiftmodule"
        module_cache = self.default / "ModuleCache.noindex/keep"
        for path in (stale_module, module_cache):
            path.parent.mkdir(parents=True)
            path.write_bytes(b"cached")

        self.archive()
        self.assertFalse(stale_module.exists())
        self.assertTrue(module_cache.exists())

        stale_module.parent.mkdir(parents=True)
        stale_module.write_bytes(b"cached")
        self.archive()
        self.assertTrue(stale_module.exists())

        for changed_input in (self.loom_manifest, self.prelink_wrapper):
            stale_module.parent.mkdir(parents=True, exist_ok=True)
            stale_module.write_bytes(b"cached")
            changed_input.write_text(changed_input.read_text() + "\n")
            self.archive()
            self.assertFalse(stale_module.exists())
            self.assertTrue(module_cache.exists())

    def test_job_variables_do_not_reach_xcodebuild(self):
        self.archive(CI_JOB_ID="18586980969", GITLAB_USER_LOGIN="runner", BETA_NOTES_SINCE="7c8d0e0c55",
                     BUILD_TIMING_LOG=str(self.root / "timings.tsv"), TELEGRAM_BUILD_LOCK_HELD="1")
        arguments = self.arguments.read_text().splitlines()
        prefix = arguments[2:arguments.index("xcodebuild")]
        unset = {prefix[index + 1] for index in range(0, len(prefix), 2) if prefix[index] == "-u"}
        self.assertEqual(len(prefix), 2 * len(unset))
        self.assertTrue({"CI_JOB_ID", "GITLAB_USER_LOGIN", "BETA_NOTES_SINCE", "BUILD_TIMING_LOG"} <= unset, unset)
        self.assertNotIn("CI", unset)
        self.assertFalse(any(name.startswith("TELEGRAM_") for name in unset), unset)

    def test_xcode_26_product_folder_is_checked_for_link_records(self):
        configured = self.root / "selected cache"
        self.stamp_archive(configured)
        binary = configured / str(SHAREDCORE).replace("SharedCore-product-t.build", "SharedCore product.build") / "arm64/Binary/SharedCore"
        binary.parent.mkdir(parents=True)
        binary.write_bytes(b"binary")
        self.archive(TELEGRAM_DERIVED_DATA_PATH=str(configured))
        self.assertFalse(binary.exists())

    def test_incremental_install_recreates_stripped_dsym_inputs(self):
        self.stamp_archive(self.default)
        intermediates = self.default / ARCHIVE_INTERMEDIATES
        stripped = [
            intermediates / "InstallationBuildProductsLocation/Applications/Telegram.app/Contents/MacOS/Telegram",
            intermediates / "IntermediateBuildFilesPath/UninstalledProducts/macosx/TelegramShare.appex/Contents/MacOS/TelegramShare",
        ]
        linked = [
            intermediates / "IntermediateBuildFilesPath/Telegram.build/Release" / f"{target}.build/Objects-normal/{arch}/Binary/{target}"
            for target in ("Telegram", "TelegramShare")
            for arch in ("arm64", "x86_64")
        ]
        for binary in stripped + linked:
            binary.parent.mkdir(parents=True)
            binary.write_bytes(b"binary")

        self.archive()

        for binary in stripped:
            self.assertFalse(binary.exists(), str(binary))
        for binary in linked:
            self.assertEqual(binary.read_bytes(), b"binary")

    @unittest.skipUnless(sys.platform == "darwin", "archive-release.sh copies the products with ditto")
    def test_installed_products_and_their_symbols_form_the_archive(self):
        configured = self.root / "selected cache"
        self.stamp_archive(configured)
        intermediates = configured / ARCHIVE_INTERMEDIATES
        contents = intermediates / "InstallationBuildProductsLocation/Applications/Telegram.app/Contents"
        (contents / "Frameworks/SharedCore.framework/Versions/A").mkdir(parents=True)
        (contents / "Frameworks/SharedCore.framework/SharedCore").symlink_to("Versions/A/SharedCore")
        (contents / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "ru.keepcoder.Telegram",
                                                               "CFBundleShortVersionString": "13.3", "CFBundleVersion": "283646"}))
        for name in ["Telegram.app.dSYM", "SharedCore.framework.dSYM", "loom-screens.dSYM"]:
            (intermediates / "BuildProductsPath/Release" / name / "Contents").mkdir(parents=True)
        (intermediates / "BuildProductsPath/Release/Engine.xcframework-macos.signature").write_text("signature")
        archive = self.root / "output/Telegram.xcarchive"
        (archive / "dSYMs/Old.app.dSYM").mkdir(parents=True)
        result = subprocess.run(
            ["bash", "buildbox/archive-release.sh", str(self.root / "archive.log"), "BETA", str(archive), str(self.root / "exports")],
            cwd=self.project, env=dict(self.env, TELEGRAM_DERIVED_DATA_PATH=str(configured), TEST_INSTALL_SUCCEEDS="1"),
            text=True, capture_output=True,
        )
        self.assertEqual(result.returncode, 77, result.stdout + result.stderr)
        self.assertEqual(self.arguments.read_text().splitlines()[0], "sharedcore-exports")
        framework = archive / "Products/Applications/Telegram.app/Contents/Frameworks/SharedCore.framework"
        self.assertTrue((framework / "SharedCore").is_symlink())
        self.assertEqual(sorted(path.name for path in (archive / "dSYMs").iterdir()),
                         ["SharedCore.framework.dSYM", "Telegram.app.dSYM", "loom-screens.dSYM"])
        self.assertEqual((archive / "Signatures/Engine.xcframework-macos.signature").read_text(), "signature")
        info = plistlib.loads((archive / "Info.plist").read_bytes())
        self.assertEqual(info["ArchiveVersion"], 2)
        self.assertEqual(info["SchemeName"], "Release")
        self.assertEqual(info["ApplicationProperties"], {"ApplicationPath": "Applications/Telegram.app",
                                                         "CFBundleIdentifier": "ru.keepcoder.Telegram",
                                                         "CFBundleShortVersionString": "13.3", "CFBundleVersion": "283646"})
        self.assertTrue((contents / "Info.plist").is_file())


if __name__ == "__main__":
    unittest.main()
