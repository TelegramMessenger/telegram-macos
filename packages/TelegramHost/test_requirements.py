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
             "submodules/tg_owt/CMakeLists.txt", "submodules/tgcalls/tgcalls",
             "submodules/telegram-ios/submodules/.keep", "submodules/telegram-ios/third-party/td/td/CMakeLists.txt")

    def check(self, system, absent=(), calls=False):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            for name in self.paths:
                if not any(name.startswith(prefix + "/") for prefix in absent):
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

    def test_existing_checkout_diagnostics(self):
        absent = ("packages/Loom", "third-party/widget-sandbox")
        self.assertEqual(self.check("Windows", absent), self.expected(absent))

    def test_call_engine_checkout_diagnostics(self):
        absent = ("submodules/tg_owt", "submodules/tgcalls")
        self.assertEqual(self.check("Windows", absent, calls=True), self.expected(absent))
        self.assertEqual(self.check("Linux", calls=True), [])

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


if __name__ == "__main__":
    unittest.main()


class CheckDiagnosticsTests(unittest.TestCase):
    def test_pkg_config_error_on_one_library_continues_checking_others(self):
        libraries = {"broken": ("libbroken", "broken"), "missing": ("libmissing", "missing")}
        results = [subprocess.CompletedProcess([], 1), subprocess.CompletedProcess([], 2), subprocess.CompletedProcess([], 1)]
        with patch.object(requirements.shutil, "which", return_value="/bin/tool"), patch.object(requirements, "distribution", return_value={}), patch.object(requirements.subprocess, "run", side_effect=results):
            problems = requirements.linux_problems([], libraries)
        self.assertTrue(any("pkg-config could not check broken" in p for p in problems), problems)
        self.assertIn("missing development files: missing", problems)

    def test_relative_services_package_mismatch_is_reported(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / "repo"
            (root / "packages/PlatformServices").mkdir(parents=True)
            engine = root / "engine"
            (engine / "native").mkdir(parents=True)
            (engine / "native/Cargo.toml").touch()
            (engine / "Package.swift").write_text('let servicesPackage = "../other/PlatformServices"\n', encoding="utf-8")
            with patch.object(requirements.shutil, "which", return_value="/bin/tool"), patch.object(requirements, "check_version"), patch.object(requirements, "checkout_problems", return_value=[]):
                with self.assertRaises(SystemExit) as ctx:
                    requirements.check(root, "Darwin", engine, [], [])
        self.assertIn("the engine uses", str(ctx.exception))

    def test_spaces_in_later_unbuilt_folder_are_reported(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            clean_ffmpeg = root / "ffmpeg"
            spaced_calls = root / "my calls"
            with patch.object(requirements.shutil, "which", return_value="/bin/tool"), patch.object(requirements, "check_version"), patch.object(requirements, "linux_problems", return_value=[]), patch.object(requirements, "checkout_problems", return_value=[]):
                with self.assertRaises(SystemExit) as ctx:
                    requirements.check(root, "Linux", None, [spaced_calls], [clean_ffmpeg])
        self.assertIn(f"{spaced_calls} has a space in it", str(ctx.exception))
