import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
import requirements


@unittest.skipUnless(sys.platform == "linux" and shutil.which("pkg-config"), "requires Linux and pkg-config")
class LinuxRequirementsTests(unittest.TestCase):
    def test_preflight_requires_nm_only_on_linux_with_prebuilt_libraries(self):
        with tempfile.TemporaryDirectory() as folder, patch.dict(os.environ, {"PATH": folder}):
            for system in ("Linux", "Windows", "Darwin"):
                with self.subTest(system=system):
                    with self.assertRaises(SystemExit) as error:
                        requirements.check(Path(folder), system, None, (), ())
                    missing = [line for line in str(error.exception).splitlines() if line.startswith("- missing programs:")]
                    self.assertEqual(missing, ["- missing programs: cc, nm"] if system == "Linux" else [])

    def test_linux_nasm_requirement_depends_on_architecture(self):
        with tempfile.TemporaryDirectory() as folder, patch.dict(os.environ, {"PATH": folder}):
            for machine, expects_nasm in (("x86_64", True), ("aarch64", False)):
                for calls, ffmpeg in (((Path(folder, "calls"),), ()), ((), (Path(folder, "ffmpeg"),))):
                    with self.subTest(machine=machine, calls=bool(calls)), patch.object(
                        requirements.platform, "machine", return_value=machine
                    ):
                        with self.assertRaises(SystemExit) as error:
                            requirements.check(Path(folder), "Linux", None, calls, ffmpeg)
                        missing = next(line for line in str(error.exception).splitlines()
                                       if line.startswith("- missing programs:"))
                        self.assertEqual("nasm" in missing.partition(": ")[2].split(", "), expects_nasm)

    def test_pkg_config_checks_available_libraries_together(self):
        libraries = {"a": ("liba", "a"), "b": ("libb", "b")}
        with patch.object(requirements.shutil, "which", return_value="/bin/tool"), \
                patch.object(requirements.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)) as run:
            self.assertEqual(requirements.linux_problems([], libraries), [])
        run.assert_called_once_with(["pkg-config", "--exists", "a", "b"], capture_output=True)

    def test_pkg_config_batch_failure_keeps_individual_diagnostics(self):
        libraries = {"a": ("liba", "a"), "b": ("libb", "b")}
        results = [subprocess.CompletedProcess([], code) for code in (1, 0, 1)]
        with patch.object(requirements.shutil, "which", return_value="/bin/tool"), \
                patch.object(requirements, "distribution", return_value={}), \
                patch.object(requirements.subprocess, "run", side_effect=results):
            self.assertIn("missing development files: b", requirements.linux_problems([], libraries))

    def test_pkg_config_launch_failure_does_not_recommend_libraries(self) -> None:
        import resource

        limits = resource.getrlimit(resource.RLIMIT_NOFILE)
        try:
            resource.setrlimit(resource.RLIMIT_NOFILE, (0, limits[1]))
            problems = requirements.linux_problems([], requirements.APP_LIBRARIES)
        finally:
            resource.setrlimit(resource.RLIMIT_NOFILE, limits)

        self.assertTrue(any("pkg-config could not check" in problem for problem in problems), problems)
        self.assertFalse(any("missing development files" in problem or "install them with" in problem for problem in problems), problems)

class CheckoutTests(unittest.TestCase):
    paths = ("packages/Loom/Devkit/gpui/Cargo.toml", "third-party/widget-sandbox/Package.swift",
             "submodules/tlottie/Cargo.toml", "submodules/tinyasr/Cargo.toml", "submodules/libprisma/libprisma/grammars.dat",
             "submodules/tg_owt/CMakeLists.txt", "submodules/tg_owt/src/api/audio_codecs/audio_decoder_factory.h", "submodules/tgcalls/tgcalls",
             "submodules/telegram-ios/third-party/mtproto-engine/rust-toolchain.toml",
             "submodules/telegram-ios/submodules/.keep", "submodules/telegram-ios/third-party/td/td/CMakeLists.txt")

    def check(self, system, absent=(), calls=False):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            for name in self.paths:
                if not any(name == prefix or name.startswith(prefix + "/") for prefix in absent):
                    path = root / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.touch()
            return requirements.checkout_problems(root, system, True, calls, False)

    def expected(self, names):
        return [f"not checked out: {', '.join(names)}. No SSH key is needed with: {requirements.SSH_FREE} {' '.join(names)}"] if names else []

    def test_native_helper_checkouts(self):
        for system in ("Linux", "Windows", "Darwin"):
            for absent in ((), ("submodules/tlottie",), ("submodules/tinyasr",), ("submodules/tlottie", "submodules/tinyasr")):
                with self.subTest(system=system, absent=absent):
                    self.assertEqual(self.check(system, absent), self.expected(absent if system != "Darwin" else ()))

    def test_staged_engine_still_needs_the_native_helpers_toolchain(self):
        missing = ("submodules/telegram-ios/third-party/mtproto-engine",)
        for system in ("Linux", "Windows"):
            with self.subTest(system=system):
                problems = self.check(system, missing)
                self.assertEqual(len(problems), 1)
                self.assertIn("git -C submodules/telegram-ios submodule update --init -- third-party/mtproto-engine", problems[0])
                self.assertTrue(any(requirements.TELEGRAM_IOS in p for p in self.check(system, ("submodules/telegram-ios",))))
        self.assertEqual(self.check("Darwin", missing), [])

    def test_existing_checkout_diagnostics(self):
        absent = ("packages/Loom", "third-party/widget-sandbox")
        self.assertEqual(self.check("Windows", absent), self.expected(absent))

    def test_webrtc_checkout_for_call_audio(self):
        webrtc = "submodules/tg_owt"
        header = webrtc + "/src/api/audio_codecs/audio_decoder_factory.h"
        cmake = webrtc + "/CMakeLists.txt"
        expected = self.expected((webrtc,))
        self.assertEqual(self.check("Darwin", (cmake,)), [])
        for system in ("Darwin", "Linux", "Windows"):
            for missing in (webrtc, header):
                with self.subTest(system=system, missing=missing):
                    self.assertEqual(self.check(system, (missing,), calls=system != "Darwin"), expected)
        for system in ("Linux", "Windows"):
            with self.subTest(system=system):
                self.assertEqual(self.check(system, (cmake,), calls=True), expected)
                self.assertEqual(self.check(system, (webrtc,)), [])

    def test_call_engine_checkout_diagnostics(self):
        absent = ("submodules/tg_owt", "submodules/tgcalls")
        self.assertEqual(self.check("Windows", absent, calls=True), self.expected(absent))
        self.assertEqual(self.check("Linux", calls=True), [])

    def test_mac_always_compiles_the_calls(self):
        self.assertEqual(self.check("Darwin"), [])
        self.assertEqual(self.check("Darwin", ("submodules/tgcalls",)), self.expected(("submodules/tgcalls",)))
        self.assertEqual(self.check("Darwin", ("submodules/telegram-ios/third-party/td",)), [
            "not checked out in telegram-ios: third-party/td/td: git -C submodules/telegram-ios submodule update --init -- third-party/td/td"])
        self.assertIn(requirements.TELEGRAM_IOS, self.check("Darwin", ("submodules/telegram-ios",))[0])
        for system in ("Linux", "Windows"):
            self.assertEqual(self.check(system, ("submodules/tgcalls", "submodules/telegram-ios/third-party/td")), [])

@unittest.skipUnless(shutil.which("git"), "requires Git")
class WindowsCheckoutLinkTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.git("init", "-q")
        self.git("config", "core.symlinks", "false")

    def git(self, *args, data=None):
        return subprocess.run(["git", "-C", str(self.root), *args], input=data, capture_output=True, check=True).stdout

    def link(self, name, target=b"real.swift"):
        oid = self.git("hash-object", "-w", "--stdin", data=target).strip().decode("ascii")
        self.git("update-index", "--add", "--cacheinfo", f"120000,{oid},{name}")
        self.git("checkout-index", "-f", "--", name)
        file = self.root / name
        self.assertFalse(file.is_symlink())
        self.assertEqual(file.read_bytes(), target)
        return file

    def test_exact_placeholder_is_reported_but_source_copy_is_not(self):
        name = "packages/Example/Sources/space \u00e9 name.swift"
        link = self.link(name)
        self.assertIn(name, "\n".join(requirements.checkout_problems(self.root, "Windows", True, False, False)))
        self.assertNotIn(name, "\n".join(requirements.checkout_problems(self.root, "Linux", True, False, False)))
        link.write_text("let value = 42\n", encoding="utf-8")
        self.assertEqual([p for p in requirements.checkout_problems(self.root, "Windows", True, False, False) if "Git checked out Swift symlinks" in p], [])
        link.unlink()
        self.assertEqual([p for p in requirements.checkout_problems(self.root, "Windows", True, False, False) if "Git checked out Swift symlinks" in p], [])

    def test_multiple_placeholders_and_materialized_files_keep_their_own_targets(self):
        names = [f"packages/Example/Sources/{name}.swift" for name in ("a", "b", "c", "d")]
        self.link(names[0], b"first.swift")
        self.link(names[1], b"other.swift").write_bytes(b"first.swift")
        self.link(names[2], b"longer\nname.swift")
        self.link(names[3], b"first.swift")
        problems = requirements.windows_link_problems(self.root)
        self.assertEqual(len(problems), 1)
        self.assertIn(", ".join((names[0], names[2], names[3])), problems[0])
        self.assertNotIn(names[1], problems[0])

    def test_test_only_and_generated_sources_do_not_block_app(self):
        self.link("packages/Example/Tests/ExampleTests/Bootstrap.swift")
        self.link("packages/InlineStickerLayer/Sources/InlineStickersShare/InlineStickersContext.swift")
        self.assertEqual([p for p in requirements.checkout_problems(self.root, "Windows", True, False, False) if "Git checked out Swift symlinks" in p], [])

    def test_real_symlink_is_not_a_placeholder(self):
        name = "packages/Example/Sources/link.swift"
        link = self.link(name)
        link.unlink()
        (link.parent / "real.swift").write_text("let value = 42\n", encoding="utf-8")
        try:
            os.symlink("real.swift", link)
        except OSError as error:
            self.skipTest(f"creating symlinks is not available: {error}")
        self.assertTrue(link.is_symlink())
        self.assertNotIn(name, "\n".join(requirements.checkout_problems(self.root, "Windows", True, False, False)))

    def test_archive_has_no_index(self):
        with tempfile.TemporaryDirectory() as folder:
            self.assertEqual([p for p in requirements.checkout_problems(Path(folder), "Windows", True, False, False) if "Git checked out Swift symlinks" in p], [])


class WindowsSDKTests(unittest.TestCase):
    def probe(self, code, error="", environment=None, swift="swift"):
        def run(args, **kwargs):
            self.assertEqual(args[:3], ["swift", "package", "--package-path"])
            self.assertEqual(args[4:], ["--manifest-cache", "none", "dump-package"])
            manifest = Path(args[3], "Package.swift")
            self.assertIn("import PackageDescription", manifest.read_text(encoding="utf-8"))
            self.assertNotIn("SDKROOT", os.environ)
            return subprocess.CompletedProcess(args, code, "", error)
        with patch.dict(os.environ, environment or {}, clear=True), patch.object(requirements.shutil, "which", return_value=swift), patch.object(requirements.subprocess, "run", side_effect=run) as execute:
            problems = requirements.windows_sdk_problems()
            return problems, execute.call_count

    def test_missing_sdk_is_diagnosed_only_for_the_native_manifest_error(self):
        problems, count = self.probe(1, "error: unable to load standard library for target 'x86_64-unknown-windows-msvc'")
        self.assertEqual(count, 1)
        self.assertEqual(len(problems), 1)
        self.assertIn("SDKROOT", problems[0])

    def test_inferred_sdk_and_unrelated_manifest_failure_are_not_rejected(self):
        self.assertEqual(self.probe(0), ([], 1))
        self.assertEqual(self.probe(1, "some other manifest error"), ([], 1))

    def test_explicit_sdk_and_missing_swift_do_not_launch_a_probe(self):
        self.assertEqual(self.probe(0, environment={"SDKROOT": "C:/Swift/Windows.sdk"}), ([], 0))
        self.assertEqual(self.probe(0, swift=None), ([], 0))


class InterruptedLinuxCacheTests(unittest.TestCase):
    def test_completed_and_interrupted_cache_diagnostics(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            output = folder / requirements.windows_arch()
            output.mkdir()
            (output / "stamp").write_text("complete")
            completed = requirements.interrupted_builds([folder], "Linux")[0]
            self.assertIn("completed build stamp", completed)
            self.assertNotIn("remove it", completed)
            (output / "unfinished").touch()
            interrupted = requirements.interrupted_builds([folder], "Linux")[0]
            self.assertIn("stopped before its end", interrupted)
            self.assertIn("remove it", interrupted)
            self.assertEqual(requirements.interrupted_builds([folder / "absent"], "Linux"), [])


class LinkerProbeTests(unittest.TestCase):
    def test_a_stalled_swift_linker_probe_reports_a_timeout(self):
        with patch.object(requirements.shutil, "which", return_value="/swift"), \
                patch.object(requirements.subprocess, "run", side_effect=subprocess.TimeoutExpired("swift", 120)) as run:
            message = requirements.swift_linker_problem()
        self.assertIn("timed out after 120 seconds", message)
        self.assertEqual(run.call_args.kwargs["timeout"], 120)


class PathSpaceCheckTests(unittest.TestCase):
    def test_check_reports_space_in_calls_when_ffmpeg_path_has_no_space(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            ffmpeg = root / "ffmpeg"
            calls = root / "my calls"
            with patch.object(requirements, "check_version"), \
                    patch.object(requirements, "linux_problems", return_value=[]), \
                    patch.object(requirements, "checkout_problems", return_value=[]), \
                    patch.object(requirements, "interrupted_builds", return_value=[]):
                with self.assertRaises(SystemExit) as stopped:
                    requirements.check(root, "Linux", None, [calls], [ffmpeg])
            self.assertIn(f"{calls} has a space in it", stopped.exception.code)


if __name__ == "__main__":
    unittest.main()
