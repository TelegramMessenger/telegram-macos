import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
spec = importlib.util.spec_from_file_location("flat_generation", ROOT / "scripts/prepare-flat-serialization.py")
flat_generation = importlib.util.module_from_spec(spec)
spec.loader.exec_module(flat_generation)


def write(path, contents):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(contents)
    return path


def run(command, **kwargs):
    return subprocess.run(command, check=True, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, **kwargs)


class TemporaryTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="telegram ci tests ")
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)


    def cacheRoot(self):
        directory = tempfile.TemporaryDirectory(prefix="telegram ci caches ")
        self.addCleanup(directory.cleanup)
        return directory.name


@unittest.skipUnless(sys.platform == "darwin", "scripts/flatc is a Mac binary")
class FlatSerializationTests(TemporaryTest):
    def setUp(self):
        super().setUp()
        (self.root / "scripts").mkdir()
        (self.root / "scripts/flatc").symlink_to(ROOT / "scripts/flatc")
        base = self.root / "submodules/telegram-ios/submodules/TelegramCore/FlatSerialization"
        self.model = write(base / "Models/Sample.fbs", "namespace Test;\ntable Sample { value:int (id: 0); }\n")
        self.output = base / "Sources/Sample_generated.swift"

    def test_unchanged_generation_preserves_timestamps_and_removes_obsolete_files(self):
        flat_generation.prepare(self.root)
        before = self.output.stat().st_mtime_ns
        obsolete = write(self.output.parent / "Obsolete.swift", "obsolete")
        flat_generation.prepare(self.root)
        self.assertEqual(before, self.output.stat().st_mtime_ns)
        self.assertFalse(obsolete.exists())

    def test_changed_model_and_missing_output_are_regenerated(self):
        flat_generation.prepare(self.root)
        before = self.output.read_bytes()
        self.model.write_text("namespace Test;\ntable Sample { value:long (id: 0); }\n")
        flat_generation.prepare(self.root)
        self.assertNotEqual(before, self.output.read_bytes())
        self.output.unlink()
        flat_generation.prepare(self.root)
        self.assertTrue(self.output.is_file())

    def test_failed_generation_keeps_previous_output(self):
        flat_generation.prepare(self.root)
        before = self.output.read_bytes()
        self.model.write_text("invalid schema")
        with self.assertRaises(subprocess.CalledProcessError):
            flat_generation.prepare(self.root)
        self.assertEqual(before, self.output.read_bytes())

    def test_successful_but_incomplete_generator_does_not_publish(self):
        flat_generation.prepare(self.root)
        before = self.output.read_bytes()
        (self.root / "scripts/flatc").unlink()
        executable = write(self.root / "scripts/flatc", "#!/bin/sh\nexit 0\n")
        executable.chmod(0o755)
        with self.assertRaises(RuntimeError):
            flat_generation.prepare(self.root)
        self.assertEqual(before, self.output.read_bytes())


LEAN_GENERATOR = """#!/bin/bash
set -euo pipefail
package="$(cd "$(dirname "$0")" && pwd)"
printf 'run\n' >> "$package/../../../../../runs"
out="$package/SwiftPMGenerated"
swift_out="$package/../Sources/State/Core/SwiftPMGenerated"
index_out="$package/../../Postbox/Sources/SwiftPMGenerated"
mkdir -p "$index_out"
printf 'index\n' > "$index_out/SyncIndexBindings.swift"
rm -rf "$out" "$swift_out"
mkdir -p "$out/src" "$swift_out"
cat "$package/SyncCore/Core.lean" > "$out/src/core.c"
if [ -n "${FAIL_GENERATION:-}" ]; then exit 3; fi
printf 'bindings\n' > "$swift_out/SyncCoreBindings.swift"
"""


class LeanGenerationTests(TemporaryTest):
    def setUp(self):
        super().setUp()
        upstream = self.root / "submodules/telegram-ios"
        self.core = upstream / "submodules/TelegramCore"
        self.package = self.core / "SyncCore"
        shutil.copy2(ROOT / "scripts/prepare-lean-sync-core.py", write(self.root / "scripts/prepare-lean-sync-core.py", ""))
        write(self.package / "generate-swiftpm.sh", LEAN_GENERATOR)
        write(self.package / ".gitignore", "SwiftPMGenerated/\n.swiftpm-work/\n")
        self.source = write(self.package / "SyncCore/Core.lean", "def core := 1\n")
        write(self.package / "BUILD", "lean_library()\n")
        self.driver = write(upstream / "build-system/lean/lean_build.py", "driver = 1\n")
        write(upstream / "third-party/lean-runtime/runtime_lean_exports.txt", "lean_io_prim\n")
        write(self.root / ".gitignore", "/.build/\nruns\nSources/State/Core/SwiftPMGenerated/\n")
        self.lean = write(self.root / "toolchain/bin/lean", "#!/bin/sh\necho 'Lean (version 4.34.1, commit 5045d00)'\n")
        self.lean.chmod(0o755)
        run(["git", "init", "-q", str(self.root)])
        run(["git", "-C", str(self.root), "add", "."])
        run(["git", "-C", str(self.root), "-c", "user.name=CI Test", "-c", "user.email=ci@example.invalid", "commit", "-qm", "fixture"])
        self.output = self.package / "SwiftPMGenerated/src/core.c"
        self.bindings = self.core / "Sources/State/Core/SwiftPMGenerated/SyncCoreBindings.swift"

    def prepare(self, **environment):
        return subprocess.run(["python3", str(self.root / "scripts/prepare-lean-sync-core.py")], cwd=self.root, text=True, capture_output=True,
                              env=dict(os.environ, LEAN_TOOLCHAIN=str(self.root / "toolchain"), **environment))

    def runs(self):
        path = self.root / "runs"
        return len(path.read_text().splitlines()) if path.exists() else 0

    def test_unchanged_inputs_and_outputs_skip_the_generator_and_keep_timestamps(self):
        self.assertEqual(self.prepare().returncode, 0)
        before = self.output.stat().st_mtime_ns
        write(self.package / ".swiftpm-work/olean/Core.olean", "work")
        result = self.prepare()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("up to date", result.stdout)
        self.assertEqual(self.runs(), 1)
        self.assertEqual(before, self.output.stat().st_mtime_ns)

    def test_missing_postbox_bindings_regenerate(self):
        index = self.core.parent / "Postbox/Sources/SwiftPMGenerated/SyncIndexBindings.swift"
        self.assertEqual(self.prepare().returncode, 0)
        index.unlink()
        self.assertEqual(self.prepare().returncode, 0)
        self.assertEqual(index.read_text(), "index\n")
        self.assertEqual(self.runs(), 2)

    def test_changed_inputs_regenerate(self):
        self.prepare()
        changes = [
            lambda: self.source.write_text("def core := 2\n"),
            lambda: write(self.package / "SyncCore/New.lean", "def added := 1\n"),
            lambda: self.driver.write_text("driver = 2\n"),
            lambda: self.lean.write_text("#!/bin/sh\necho 'Lean (version 4.34.2, commit 0000000)'\n"),
        ]
        for count, change in enumerate(changes, start=2):
            change()
            self.assertEqual(self.prepare().returncode, 0)
            self.assertEqual(self.runs(), count)
        self.assertEqual(self.output.read_text(), "def core := 2\n")

    def test_changed_or_missing_outputs_regenerate(self):
        self.prepare()
        self.output.write_text("edited")
        self.prepare()
        self.assertEqual(self.runs(), 2)
        self.assertEqual(self.output.read_text(), "def core := 1\n")
        self.bindings.unlink()
        self.prepare()
        self.assertEqual(self.runs(), 3)
        self.assertTrue(self.bindings.is_file())

    def test_regeneration_keeps_the_timestamps_of_outputs_it_writes_unchanged(self):
        self.prepare()
        bindings = self.bindings.stat()
        output = self.output.stat()
        self.source.write_text("def core := 4\n")
        self.assertEqual(self.prepare().returncode, 0)
        self.assertEqual(self.runs(), 2)
        self.assertEqual((bindings.st_ino, bindings.st_mtime_ns), (self.bindings.stat().st_ino, self.bindings.stat().st_mtime_ns))
        self.assertEqual(self.output.read_text(), "def core := 4\n")
        self.assertNotEqual(output.st_ino, self.output.stat().st_ino)
        self.assertFalse((self.root / ".build/lean-sync-core-generation/previous-outputs").exists())

    def test_failed_generation_is_never_stamped(self):
        self.prepare()
        self.source.write_text("def core := 3\n")
        result = self.prepare(FAIL_GENERATION="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.root / ".build/lean-sync-core-generation/state.json").exists())
        self.assertEqual(self.prepare().returncode, 0)
        self.assertEqual(self.runs(), 3)
        self.assertEqual(self.prepare().returncode, 0)
        self.assertEqual(self.runs(), 3)


class SyncTests(TemporaryTest):
    @unittest.skipUnless(shutil.which("rsync"), "sync-headers.sh needs rsync")
    def test_headers_preserve_unchanged_files_repair_changes_and_remove_stale_files(self):
        source = self.root / "source"
        target = self.root / "target"
        header = write(source / "nested/API.h", "first")
        write(source / "code.cpp", "not a header")
        command = ["sh", str(ROOT / "scripts/sync-headers.sh"), str(source), str(target)]
        run(command)
        copied = target / "nested/API.h"
        before = copied.stat().st_mtime_ns
        os.utime(header, (1, 1))
        write(target / "stale.h", "stale")
        write(target / "stale.cpp", "stale")
        run(command)
        self.assertEqual(before, copied.stat().st_mtime_ns)
        self.assertEqual([str(p.relative_to(target)) for p in target.rglob("*") if p.is_file()], ["nested/API.h"])
        header.write_text("other")
        os.utime(header, ns=(before, before))
        run(command)
        self.assertEqual(copied.read_text(), "other")
        header.unlink()
        run(command)
        self.assertFalse(copied.exists())

    @unittest.skipUnless(sys.platform == "darwin", "sync-source.sh serves the Mac build and needs the Mac sh")
    def test_source_sync_preserves_only_build_owned_paths(self):
        source = self.root / "checkout"
        target = self.root / "build"
        write(source / "tracked.swift", "new")
        write(target / "removed.swift", "old")
        preserved = [
            "core-xprojects/libopus/build/libopus.a",
            "core-xprojects/tlottie/build/libtlottie.a",
            "packages/WalletEngine/wallet_engineFFI.xcframework/Info.plist",
            "packages/WalletEngine/Sources/WalletEngineFFI/WalletEngineFFI.swift",
            "submodules/telegram-ios/submodules/MTProtoRustEngine/MTProtoEngineFFI.xcframework/Info.plist",
            "submodules/tgcalls/SharedHeaders/api.h",
            "submodules/telegram-ios/submodules/OpusBinding/SharedHeaders/api.h",
            ".build/telegram-api-generation/state.json",
            "submodules/telegram-ios/build-system/SwiftTL/.build/generator",
            "submodules/telegram-ios/submodules/TelegramApi/Sources/SwiftPMGenerated/Api0.swift",
            "submodules/telegram-ios/submodules/TelegramApi/ObjC/SwiftPMGenerated/Schema.m",
            "submodules/telegram-ios/submodules/TelegramApi/Tests/SwiftPMGenerated/Tests.swift",
            "submodules/telegram-ios/submodules/TelegramCore/FlatSerialization/Sources/Sample_generated.swift",
            ".build/lean-sync-core-generation/state.json",
            "submodules/telegram-ios/submodules/TelegramCore/SyncCore/SwiftPMGenerated/src/core.c",
            "submodules/telegram-ios/submodules/TelegramCore/Sources/State/Core/SwiftPMGenerated/SyncCoreBindings.swift",
            "Telegram-Mac/Release.xcconfig",
        ]
        for name in preserved:
            write(target / name, "cached")
            write(source / name, "checkout copy")
        write(source / ".ci-build-logs/archive.log", "log")
        write(source / "tools/loom/require-engine.sh", "exit 0\n")
        run(["sh", str(ROOT / "buildbox/sync-source.sh"), str(source), str(target)])
        for name in preserved:
            self.assertEqual((target / name).read_text(), "cached", name)
        self.assertFalse((target / "removed.swift").exists())
        self.assertFalse((target / ".ci-build-logs").exists())
        self.assertEqual((target / "tracked.swift").read_text(), "new")
        for name in preserved:
            (source / name).unlink()
        shutil.rmtree(source / "packages/WalletEngine/Sources")
        run(["sh", str(ROOT / "buildbox/sync-source.sh"), str(source), str(target)])
        self.assertTrue(all((target / name).exists() for name in preserved))

    @unittest.skipUnless(sys.platform == "darwin", "sync-source.sh serves the Mac build and needs the Mac sh")
    def test_source_sync_keeps_the_build_copy_timestamps_of_rewritten_unchanged_files(self):
        source = self.root / "checkout"
        target = self.root / "build"
        write(source / "tools/loom/require-engine.sh", "exit 0\n")
        unchanged = write(source / "Sources/Unchanged.swift", "same contents")
        edited = write(source / "Sources/Edited.swift", "before")
        run(["sh", str(ROOT / "buildbox/sync-source.sh"), str(source), str(target)])
        built = (target / "Sources/Unchanged.swift").stat().st_mtime
        edited.write_text("after!")
        for path in (unchanged, edited):
            os.utime(path, (built + 60, built + 60))
        result = run(["sh", str(ROOT / "buildbox/sync-source.sh"), str(source), str(target)])
        self.assertIn("source-sync: 1 files", result.stdout)
        self.assertEqual((target / "Sources/Unchanged.swift").stat().st_mtime, built)
        self.assertEqual(unchanged.stat().st_mtime, built)
        self.assertEqual((target / "Sources/Edited.swift").read_text(), "after!")
        self.assertEqual((target / "Sources/Edited.swift").stat().st_mtime, built + 60)

    def test_timing_preserves_failure_status(self):
        timing = self.root / "timings.tsv"
        environment = dict(os.environ, BUILD_TIMING_LOG=str(timing))
        result = subprocess.run(["sh", str(ROOT / "scripts/time-step.sh"), "failure", "sh", "-c", "exit 37"], env=environment, capture_output=True)
        self.assertEqual(result.returncode, 37)
        self.assertEqual(timing.read_text().split("\t")[::2], ["failure", "37\n"])


@unittest.skipUnless(sys.platform == "darwin", "configure_frameworks.sh builds the Mac frameworks and needs the Mac sh")
class FrameworkTests(TemporaryTest):
    libraries = ["OpenH264", "OpenSSL", "libopus", "libvpx", "mozjpeg", "libwebp", "dav1d", "ffmpeg", "webrtc", "tde2e", "wallet-engine", "mtproto-engine", "nova-engine", "speech-native"]
    projects = ["OpenH264", "OpenSSLEncryption", "libopus", "libvpx", "Mozjpeg", "libwebp", "dav1d", "ffmpeg", "webrtc", "tde2e", "WalletEngine", "MTProtoEngine", "NovaEngine", "SpeechNative"]

    def setUp(self):
        super().setUp()
        helper = Path("tools/farm/fwlib/framework_inputs.py")
        (self.root / helper.parent).mkdir(parents=True)
        shutil.copy2(ROOT / helper, self.root / helper)
        for name in ["configure_frameworks.sh", "framework-inputs.sh", "sync-headers.sh", "time-step.sh", "check-wallet-engine-bindings.sh"]:
            destination = self.root / "scripts" / name
            destination.parent.mkdir(exist_ok=True)
            shutil.copy2(ROOT / "scripts" / name, destination)
        for name in ["prepare-telegram-api.py", "prepare-flat-serialization.py", "prepare-lean-sync-core.py"]:
            write(self.root / "scripts" / name, "")
        write(self.root / "scripts/rebuild", "no")
        (self.root / "buildbox").mkdir(exist_ok=True)
        shutil.copy2(ROOT / "buildbox/cache-paths.sh", self.root / "buildbox/cache-paths.sh")
        write(self.root / "core-xprojects/tlottie/build.sh", "exit 0\n")
        write(self.root / "core-xprojects/litehtml-parser/build.sh", "exit 0\n")
        write(self.root / "core-xprojects/tinyasr/build.sh", "exit 0\n")
        write(self.root / "core-xprojects/wallet-engine/wallet-engine/prune-ffi.py", "import sys\nsys.stdout.write(open(sys.argv[2]).read())\n")
        write(self.root / "core-xprojects/wallet-engine/wallet-engine/ffi-allowlist.txt", "fixture\n")
        write(self.root / "submodules/telegram-ios/third-party/opus/opus-1.6.1.tar.gz", "opus fixture")
        write(self.root / "third-party/speech-native/Cargo.toml", "speech fixture\n")
        write(self.root / "submodules/telegram-ios/third-party/tinyasr/patches/0001-fixture.patch", "patch fixture\n")
        write(self.root / "submodules/telegram-ios/third-party/mtproto-engine/rust-toolchain.toml", 'channel = "fixture"\n')
        for lib, project in zip(self.libraries, self.projects):
            write(self.root / f"core-xprojects/{lib}/{project}.xcodeproj/project.pbxproj", "fixture")
        for name in ["submodules/telegram-ios/third-party/rnnoise/PublicHeaders/api.h", "submodules/telegram-ios/submodules/EncryptionProvider/PublicHeaders/api.h", "submodules/telegram-ios/third-party/mozjpeg/mozjpeg/api.h", "submodules/telegram-ios/third-party/td/td/api.h"]:
            write(self.root / name, "header")
        write(self.root / ".gitignore", "build/\nSharedHeaders/\n*.xcframework/\nruns\nbin/\nWalletEngineFFI.swift\n")
        run(["git", "init", "-q", str(self.root)])
        run(["git", "-C", str(self.root), "add", "."])
        run(["git", "-C", str(self.root), "-c", "user.name=CI Test", "-c", "user.email=ci@example.invalid", "commit", "-qm", "fixture"])
        mock_build = '''#!/bin/bash
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
while [ "$1" != "-project" ]; do shift; done
shift
LIB=$(basename "$(dirname "$1")")
echo "$LIB" >> "$ROOT/runs"
. "$ROOT/scripts/framework-inputs.sh"
mkdir -p "$ROOT/core-xprojects/$LIB/build"
if [ "$LIB" = "${FAIL_LIB:-}" ]; then exit 37; fi
framework_required_outputs "$ROOT" "$LIB" | while IFS= read -r output; do
    mkdir -p "$(dirname "$output")"
    printf 'artifact' > "$output"
done
if [ "$LIB" = "wallet-engine" ]; then
    mkdir -p "$ROOT/packages/WalletEngine/Sources/WalletEngineFFI"
    cp "$ROOT/core-xprojects/$LIB/build/WalletEngineFFI.swift" "$ROOT/packages/WalletEngine/Sources/WalletEngineFFI/WalletEngineFFI.swift"
fi
if [ "$LIB" = "nova-engine" ]; then
    (cd "$ROOT/third-party/widget-sandbox/packages/nova-engine" && shasum -a 256 BUILD_INFO NovaEngineFFI.xcframework/Info.plist > manifest.sha256)
fi
if [ "$LIB" = "speech-native" ]; then
    (cd "$ROOT/core-xprojects/speech-native/build" && shasum -a 256 libtelegram_speech.a > manifest.sha256)
fi
if [ "$LIB" = "${INCOMPLETE_LIB:-}" ]; then
    output=$(framework_required_outputs "$ROOT" "$LIB" | head -1)
    rm "$output"
fi
'''
        for name, contents in [("xcrun", mock_build), ("xcodebuild", "#!/bin/sh\nprintf 'Xcode fixture\\n'\n")]:
            executable = write(self.root / "bin" / name, contents)
            executable.chmod(0o755)
        self.environment = dict(os.environ, PATH=str(self.root / "bin") + os.pathsep + os.environ["PATH"], TELEGRAM_CACHE_ROOT=self.cacheRoot())
        self.environment.pop("BUILD_TIMING_LOG", None)

    def configure(self, **environment):
        return run(["sh", str(self.root / "scripts/configure_frameworks.sh")], cwd=self.root, env=dict(self.environment, **environment))

    def runs(self):
        return (self.root / "runs").read_text().splitlines()

    def test_cold_build_then_warm_build_skips_all_framework_invocations(self):
        self.configure()
        self.assertEqual(self.runs(), self.libraries)
        self.configure()
        self.assertEqual(self.runs(), self.libraries)

    def test_missing_native_output_and_xcframework_are_repaired(self):
        self.configure()
        (self.root / "core-xprojects/libopus/build/libopus/lib/libopus.a").unlink()
        shutil.rmtree(self.root / "packages/WalletEngine/wallet_engineFFI.xcframework")
        self.configure()
        self.assertEqual(self.runs()[len(self.libraries):], ["libopus", "wallet-engine"])
        self.configure()
        self.assertEqual(len(self.runs()), len(self.libraries) + 2)

    def test_changed_input_rebuilds_dependents_and_force_rebuilds_all(self):
        self.configure()
        write(self.root / "core-xprojects/libopus/libopus.xcodeproj/project.pbxproj", "changed")
        self.configure()
        self.assertEqual(self.runs()[len(self.libraries):], ["libopus", "ffmpeg", "webrtc"])
        write(self.root / "core-xprojects/libopus/libopus.xcodeproj/project.pbxproj", "changed again")
        self.configure()
        self.assertEqual(self.runs()[len(self.libraries) + 3:], ["libopus", "ffmpeg", "webrtc"])
        write(self.root / "scripts/rebuild", "yes")
        self.configure()
        self.assertEqual(self.runs()[-len(self.libraries):], self.libraries)

    def test_libopus_source_and_webrtc_headers_are_inputs_and_outputs(self):
        self.configure()
        write(self.root / "submodules/telegram-ios/third-party/opus/opus-1.6.1.tar.gz", "opus 1.6.2 fixture")
        self.configure()
        self.assertEqual(self.runs()[len(self.libraries):], ["libopus", "ffmpeg", "webrtc"])
        self.assertTrue((self.root / "submodules/tgcalls/SharedHeaders/libopus/webrtc/third_party/opus/src/include/opus.h").is_file())
        (self.root / "core-xprojects/libopus/build/libopus/webrtc/third_party/opus/src/include/opus.h").unlink()
        self.configure()
        self.assertEqual(self.runs()[len(self.libraries) + 3:], ["libopus"])

    def test_failed_or_incomplete_build_is_never_stamped(self):
        for variable in ["FAIL_LIB", "INCOMPLETE_LIB"]:
            with self.assertRaises(subprocess.CalledProcessError):
                self.configure(**{variable: "libopus"})
            self.assertFalse((self.root / "core-xprojects/libopus/build/.framework-stamp").exists())
        self.configure()
        self.assertTrue((self.root / "core-xprojects/libopus/build/.framework-stamp").exists())

    def test_binding_mismatch_forces_regeneration(self):
        self.configure()
        write(self.root / "packages/WalletEngine/Sources/WalletEngineFFI/WalletEngineFFI.swift", "wrong ABI")
        self.configure()
        self.assertEqual(self.runs()[len(self.libraries):], ["wallet-engine"])

    def test_missing_swift_bindings_triggers_repair(self):
        self.configure()
        bindings = self.root / "packages/WalletEngine/Sources/WalletEngineFFI/WalletEngineFFI.swift"
        bindings.unlink()
        self.configure()
        self.assertEqual(self.runs()[len(self.libraries):], ["wallet-engine"])
        self.assertTrue(bindings.is_file())
        self.configure()
        self.assertEqual(len(self.runs()), len(self.libraries) + 1)

    def test_speech_native_input_and_manifest_validation(self):
        self.configure()
        count = len(self.libraries)
        write(self.root / "third-party/speech-native/Cargo.toml", "speech updated\n")
        self.configure()
        self.assertEqual(self.runs()[count:], ["speech-native"])
        write(self.root / "core-xprojects/speech-native/build/libtelegram_speech.a", "corrupted")
        self.configure()
        self.assertEqual(self.runs()[count + 1:], ["speech-native"])
        self.configure()
        self.assertEqual(len(self.runs()), count + 2)


@unittest.skipUnless(sys.platform == "darwin", "build-mac.sh builds the Mac app and needs the Mac sh")
class ArchiveTests(TemporaryTest):
    def setUp(self):
        super().setUp()
        self.source = self.root / "checkout"
        for name in ["buildbox/build-mac.sh", "buildbox/sync-source.sh", "buildbox/sync-unchanged-times.py", "buildbox/cache-paths.sh", "buildbox/configure-update-feed.py", "buildbox/archive-release.sh", "scripts/time-step.sh"]:
            destination = self.source / name
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / name, destination)
        write(self.source / "scripts/configure_frameworks.sh", 'exit "${PREPARE_RESULT:-0}"\n')
        for name in ["buildbox/sharedcore-exports.sh", "buildbox/sharedcore-relink.py", "buildbox/sharedcore-check.sh", "buildbox/rust-library-check.sh", "buildbox/loom-publish.py", "buildbox/loom-strip-sources.py"]:
            write(self.source / name, "")
        write(self.source / "tools/loom/require-engine.sh", "exit 0\n")
        write(self.source / "packages/Loom/Package.swift", "fixture")
        write(self.source / "buildbox/prelink-ld.sh", "fixture")
        write(self.source / "skins/pack.py", 'import sys\nfrom pathlib import Path\nassert sys.argv[1:] == ["--official"]\nPath("skins/OfficialSkins").mkdir(exist_ok=True)\n')
        write(self.source / "Telegram-Mac/Release.xcconfig", "STABLE")
        for channel in ["Beta", "Alpha", "Stable", "Appstore", "AppStore"]:
            write(self.source / "configurations" / (channel + ".xcconfig"), channel)
        self.record = self.root / "archive-arguments.json"
        mock = write(self.root / "bin/xcodebuild", '''#!/usr/bin/env python3
import json
import os
from pathlib import Path
import plistlib
import sys
arguments = sys.argv[1:]
assert arguments[0] == "install"
assert Path("skins/OfficialSkins").is_dir()
Path(os.environ["ARCHIVE_RECORD"]).write_text(json.dumps(arguments))
if os.environ.get("ARCHIVE_RESULT"):
    print("error: deliberate archive failure")
    sys.exit(int(os.environ["ARCHIVE_RESULT"]))
root = Path(next(argument for argument in arguments if argument.startswith("DSTROOT=")).split("=", 1)[1])
app = root / "Applications/Telegram.app/Contents"
(app / "MacOS").mkdir(parents=True, exist_ok=True)
(app / "MacOS/Telegram").touch()
(app / "Frameworks/SharedCore.framework").mkdir(parents=True, exist_ok=True)
(app / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "org.telegram.fixture", "CFBundleVersion": "1"}))
products = Path(arguments[arguments.index("-derivedDataPath") + 1]) / "Build/Intermediates.noindex/ArchiveIntermediates/Release/BuildProductsPath/Release"
for name in ["Telegram.app.dSYM", "SharedCore.framework.dSYM"]:
    (products / name).mkdir(parents=True, exist_ok=True)
    (products / name / "symbols").write_text("symbols")
print("Build Timing Summary\\nCompileSwift: fixture")
''')
        mock.chmod(0o755)
        write(self.root / "bin/otool", '#!/bin/sh\ntest -f "$4" || exit 1\necho "${ARCHIVE_DEPENDENCY:-/usr/lib/libSystem.B.dylib}"\n').chmod(0o755)
        self.logs = self.source / ".ci-build-logs/job"
        self.logs.mkdir(parents=True)
        self.environment = dict(os.environ, PATH=str(mock.parent) + os.pathsep + os.environ["PATH"],
                                TELEGRAM_BUILD_ROOT=str(self.root / "builds"), ARCHIVE_RECORD=str(self.record),
                                CI_BUILD_LOG_DIR=str(self.logs), BUILD_TIMING_LOG=str(self.logs / "timings.tsv"),
                                TELEGRAM_CACHE_ROOT=self.cacheRoot())
        self.environment.pop("TELEGRAM_COMPILATION_CACHE", None)

    def build(self, channel="Beta", **environment):
        return run(["sh", "buildbox/build-mac.sh", channel], cwd=self.source, env=dict(self.environment, **environment))

    def test_release_channels_keep_flags_archive_symbols_and_logs(self):
        for channel, condition in [("Beta", "BETA"), ("Alpha", "ALPHA"), ("Stable", "STABLE"), ("Appstore", "APP_STORE"), ("AppStore", "APP_STORE")]:
            self.build(channel)
            arguments = json.loads(self.record.read_text())
            self.assertIn("SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) " + condition, arguments)
            self.assertIn("-showBuildTimingSummary", arguments)
            self.assertNotIn("-quiet", arguments)
            self.assertIn("COMPILATION_CACHE_ENABLE_CACHING=NO", arguments)
            output = self.root / "builds" / ("build-" + channel)
            self.assertTrue((output / "Telegram.app/Contents/Info.plist").exists())
            self.assertTrue((output / "Telegram.app.DSYM.zip").exists())
            self.assertIn("CompileSwift", (self.logs / "xcodebuild.log").read_text())
            self.assertTrue((self.logs / "frameworks.log").exists())

    def test_warm_archive_preserves_channel_config_and_cache_is_opt_in(self):
        self.build()
        config = self.root / "builds/build-Beta/telegrammacos/Telegram-Mac/Release.xcconfig"
        before = config.stat().st_mtime_ns
        self.build(TELEGRAM_COMPILATION_CACHE="YES")
        self.assertEqual(before, config.stat().st_mtime_ns)
        self.assertIn("COMPILATION_CACHE_ENABLE_CACHING=YES", json.loads(self.record.read_text()))
        self.build(TELEGRAM_COMPILATION_CACHE="NO")
        self.assertIn("COMPILATION_CACHE_ENABLE_CACHING=NO", json.loads(self.record.read_text()))

    def test_failed_preparation_never_archives_and_failed_archive_never_packages(self):
        with self.assertRaises(subprocess.CalledProcessError):
            self.build(PREPARE_RESULT="31")
        self.assertFalse(self.record.exists())
        self.build()
        with self.assertRaises(subprocess.CalledProcessError):
            self.build(ARCHIVE_RESULT="37")
        self.assertFalse((self.root / "builds/build-Beta/Telegram.app").exists())
        self.assertIn("deliberate archive failure", (self.logs / "xcodebuild.log.archive").read_text())

    def test_archive_linking_libapr_is_not_packaged(self):
        with self.assertRaises(subprocess.CalledProcessError) as failure:
            self.build(ARCHIVE_DEPENDENCY="/usr/lib/libapr-1.dylib")
        self.assertIn("Telegram links libapr", failure.exception.stderr)
        self.assertFalse((self.root / "builds/build-Beta/Telegram.app").exists())


class TlottieTests(TemporaryTest):
    @unittest.skipUnless(sys.platform == "darwin", "tlottie/build.sh builds the Mac universal library with lipo")
    def test_warm_build_preserves_library_and_does_not_reinstall_toolchain(self):
        script = self.root / "core-xprojects/tlottie/build.sh"
        script.parent.mkdir(parents=True)
        shutil.copy2(ROOT / "core-xprojects/tlottie/build.sh", script)
        write(self.root / "submodules/tlottie/Cargo.toml", "fixture")
        write(self.root / "submodules/telegram-ios/third-party/mtproto-engine/rust-toolchain.toml", 'channel = "fixture"\n')
        cargo = write(self.root / "bin/cargo", '''#!/bin/sh
set -e
while [ "$1" != "--target" ]; do shift; done
shift
mkdir -p "$CARGO_TARGET_DIR/$1/release"
printf '%s' "${LIBRARY_CONTENT:-library}" > "$CARGO_TARGET_DIR/$1/release/libtlottie.a"
''')
        rustup = write(self.root / "bin/rustup", '''#!/bin/sh
if [ "$1" = "run" ]; then exit 0; fi
if [ "$1 $2" = "target list" ]; then printf 'aarch64-apple-darwin\\nx86_64-apple-darwin\\n'; exit 0; fi
echo "unexpected rustup installation" >&2
exit 37
''')
        lipo = write(self.root / "bin/lipo", '''#!/bin/sh
if [ "$1" = "-info" ]; then exit 0; fi
cat "$2" "$3" > "$5"
''')
        for executable in [cargo, rustup, lipo]:
            executable.chmod(0o755)
        environment = dict(os.environ, CARGO=str(cargo), PATH=str(cargo.parent) + os.pathsep + os.environ["PATH"])
        run(["sh", str(script)], env=environment)
        output = script.parent / "build/libtlottie.a"
        before = output.stat().st_mtime_ns
        run(["sh", str(script)], env=environment)
        self.assertEqual(before, output.stat().st_mtime_ns)
        run(["sh", str(script)], env=dict(environment, LIBRARY_CONTENT="changed"))
        self.assertEqual(output.read_text(), "changedchanged")

    def test_linux_finds_a_rustup_that_is_not_on_the_path(self):
        script = self.root / "core-xprojects/tlottie/build.sh"
        script.parent.mkdir(parents=True)
        shutil.copy2(ROOT / "core-xprojects/tlottie/build.sh", script)
        write(self.root / "submodules/tlottie/Cargo.toml", "fixture")
        uname = write(self.root / "bin/uname", "#!/bin/sh\necho Linux\n")
        cargo = write(self.root / "home/.cargo/bin/cargo", '''#!/bin/sh
target=x86_64-unknown-linux-gnu
case " $* " in
    *" --target $target "*) ;;
    *) exit 1 ;;
esac
mkdir -p "$CARGO_TARGET_DIR/$target/release"
printf library > "$CARGO_TARGET_DIR/$target/release/libtlottie.a"
''')
        rustup = write(self.root / "home/.cargo/bin/rustup", '''#!/bin/sh
if [ "$1" = run ]; then echo x86_64-unknown-linux-gnu; fi
''')
        for executable in [uname, cargo, rustup]:
            executable.chmod(0o755)
        for name in ["dirname", "mkdir", "cp"]:
            (uname.parent / name).symlink_to(shutil.which(name))
        environment = {"HOME": str(self.root / "home"), "PATH": str(uname.parent)}
        run(["/bin/sh", str(script)], env=environment)
        self.assertEqual((script.parent / "build/libtlottie.a").read_text(), "library")
        rustup.unlink()
        with self.assertRaises(subprocess.CalledProcessError) as failure:
            run(["/bin/sh", str(script)], env=environment)
        self.assertIn("rustup was not found", failure.exception.stdout)


if __name__ == "__main__":
    unittest.main()
