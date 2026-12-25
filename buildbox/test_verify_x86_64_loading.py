import importlib.util
import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


spec = importlib.util.spec_from_file_location("verify_x86_64_loading", Path(__file__).with_name("verify-x86_64-loading.py"))
verifier = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verifier)
THIN_APP = Path(__file__).with_name("thin-app.sh")
APP_RUNPATHS = ["/usr/lib/swift", "@executable_path/../Frameworks"]
NESTED_RUNPATHS = APP_RUNPATHS + ["@executable_path/../../../../Frameworks"]
SHARED_CORE = "@rpath/SharedCore.framework/Versions/A/SharedCore"


class FocusDeploymentTests(unittest.TestCase):
    def test_only_the_independently_launched_focus_executable_can_require_macos_13(self):
        executable = "Contents/Extensions/FocusIntents.appex/Contents/MacOS/Telegram Focus Filters"
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "Contents").mkdir()
            for path, kind, major, linked, accepted in [
                (executable, verifier.MH_EXECUTE, 13, False, True),
                (executable, verifier.MH_EXECUTE, 14, False, False),
                (executable, verifier.MH_EXECUTE, 13, True, False),
                (executable, verifier.MH_DYLIB, 13, False, False),
                ("Contents/MacOS/Telegram", verifier.MH_EXECUTE, 13, False, False),
                ("Contents/PlugIns/TelegramShare.appex/Contents/MacOS/TelegramShare", verifier.MH_EXECUTE, 13, False, False),
            ]:
                with self.subTest(path=path, kind=kind, major=major, linked=linked):
                    checker = verifier.Checker(folder)
                    image = verifier.Image(checker.root / path, kind, ["x86_64"])
                    image.has_x86_64 = True
                    image.minimums = [(major, 0, 0)]
                    if linked:
                        checker.loaders[image.path] = {checker.root / "Contents/MacOS/Telegram": None}
                    checker.check_image(image)
                    self.assertEqual(not checker.problems, accepted, checker.problems)


@unittest.skipUnless(shutil.which("xcrun") and shutil.which("lipo"), "needs Xcode command line tools")
class X86LoadingTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.objects = self.root / "objects"
        self.objects.mkdir()
        self.app = self.root / "Telegram.app"
        self.contents = self.app / "Contents"
        self.frameworks = self.contents / "Frameworks"
        self.counter = 0

    def compile(self, target, output, kind, install_name=None, links=(), weak_links=(), runpaths=(), variant=None):
        self.counter += 1
        source = self.objects / f"source{self.counter}.c"
        source.write_text("int fixture_symbol(void) { return 0; }\n" if kind == "dylib" else "int main(void) { return 0; }\n")
        command = ["xcrun", "clang", "-target", target, str(source), "-o", str(output)]
        if variant:
            command += ["-darwin-target-variant", variant]
        if kind == "dylib":
            command += ["-dynamiclib", "-install_name", install_name]
        command += [str(self.library(name)) for name in links]
        for name in weak_links:
            command += ["-Wl,-weak_library," + str(self.library(name))]
        for runpath in runpaths:
            command += ["-Wl,-rpath," + runpath]
        subprocess.run(command, check=True, capture_output=True)

    def library(self, install_name):
        stub = self.objects / "stubs" / install_name.replace("@", "").lstrip("/")
        if not stub.exists():
            stub.parent.mkdir(parents=True, exist_ok=True)
            self.compile("x86_64-apple-macos10.9", stub, "dylib", install_name=install_name)
        return stub

    def binary(self, path, kind, minimum="10.13", archs=("x86_64", "arm64"), install_name=None, links=(), weak_links=(), runpaths=(), variant=None):
        path.parent.mkdir(parents=True, exist_ok=True)
        slices = []
        for arch in archs:
            self.counter += 1
            slice_path = self.objects / f"slice{self.counter}"
            if arch == "x86_64":
                self.compile(f"x86_64-apple-macos{minimum}", slice_path, kind, install_name, links, weak_links, runpaths, variant)
            else:
                self.compile("arm64-apple-macos11", slice_path, kind, install_name)
            slices.append(str(slice_path))
        subprocess.run(["lipo", "-create", *slices, "-output", str(path)], check=True, capture_output=True)

    def runtime(self, name, links=(), archs=("x86_64",), variant=None):
        self.binary(self.frameworks / f"lib{name}.dylib", "dylib", minimum="10.9", archs=archs, install_name=f"@rpath/lib{name}.dylib", links=[f"@rpath/lib{link}.dylib" for link in links], variant=variant)

    def shared_core(self, minimum="10.13", links=("@rpath/libswiftCore.dylib", "@rpath/libswiftAppKit.dylib")):
        framework = self.frameworks / "SharedCore.framework"
        if framework.exists():
            shutil.rmtree(framework)
        self.binary(framework / "Versions/A/SharedCore", "dylib", minimum=minimum, install_name=SHARED_CORE, links=links, runpaths=["/usr/lib/swift"])
        (framework / "Versions/A/Resources").mkdir()
        (framework / "Versions/Current").symlink_to("A")
        (framework / "SharedCore").symlink_to("Versions/Current/SharedCore")
        (framework / "Resources").symlink_to("Versions/Current/Resources")

    def bundle_plist(self, folder, executable):
        folder.mkdir(parents=True, exist_ok=True)
        with (folder / "Info.plist").open("wb") as handle:
            plistlib.dump({"CFBundleExecutable": executable, "LSMinimumSystemVersion": "10.13"}, handle)

    def extension(self, runpaths=NESTED_RUNPATHS):
        self.binary(self.contents / "PlugIns/TelegramShare.appex/Contents/MacOS/TelegramShare", "executable", links=["@rpath/libswiftCore.dylib", SHARED_CORE], runpaths=runpaths)

    def make_app(self):
        self.bundle_plist(self.contents, "Telegram")
        self.runtime("swiftCore")
        self.runtime("swiftCoreData", links=["swiftCore"])
        self.runtime("swiftAppKit", links=["swiftCore", "swiftCoreData"])
        self.runtime("swift_Concurrency", links=["swiftCore"], archs=("x86_64", "arm64"), variant="x86_64-apple-ios13.1-macabi")
        self.shared_core()
        self.binary(
            self.contents / "MacOS/Telegram", "executable",
            links=["@rpath/libswiftCore.dylib", "@rpath/libswiftAppKit.dylib", SHARED_CORE],
            weak_links=["@rpath/libswift_Concurrency.dylib", "@rpath/libswiftPhotosUI.dylib", "/usr/lib/swift/libswiftOSLog.dylib"],
            runpaths=APP_RUNPATHS,
        )
        self.bundle_plist(self.contents / "PlugIns/TelegramShare.appex/Contents", "TelegramShare")
        self.extension()
        self.bundle_plist(self.contents / "XPCServices/RenderService.xpc/Contents", "RenderService")
        self.binary(self.contents / "XPCServices/RenderService.xpc/Contents/MacOS/RenderService", "executable", links=["@rpath/libswiftCore.dylib"], runpaths=NESTED_RUNPATHS)
        self.binary(self.contents / "Library/LoginItems/Helper", "executable")

    def problems(self, app=None):
        return verifier.check(app or self.app)[0]

    def assertProblem(self, *parts):
        problems = self.problems()
        self.assertTrue(any(all(part in problem for part in parts) for problem in problems), "\n".join(problems))

    def test_app_with_complete_runtime_passes(self):
        self.make_app()
        problems, binaries, executables = verifier.check(self.app)
        self.assertEqual(problems, [])
        self.assertEqual((binaries, executables), (9, 4))

    def test_main_executable_using_swift_monitor_from_network_framework_fails(self):
        self.make_app()
        network_path = "/System/Library/Frameworks/Network.framework/Versions/A/Network"
        network_fixture = self.objects / "Network"
        declaration = 'void monitor_metadata(void) __asm("_$s7Network13NWPathMonitorCMa");\n'
        library_source = self.objects / "network.c"
        library_source.write_text(declaration + "void monitor_metadata(void) {}\n")
        executable_source = self.objects / "main.c"
        executable_source.write_text(declaration + "int main(void) { monitor_metadata(); return 0; }\n")
        clang = ["xcrun", "clang", "-target", "x86_64-apple-macos10.13"]
        subprocess.run(clang + [
            "-dynamiclib", "-install_name", network_path, str(library_source), "-o", str(network_fixture),
        ], check=True, capture_output=True)
        executable = self.contents / "MacOS/Telegram"
        for flags in (["-Wl,-weak_library," + str(network_fixture)], ["-Wl,-no_fixup_chains", str(network_fixture)]):
            with self.subTest(flags=flags):
                subprocess.run(clang + [str(executable_source), *flags, "-o", str(executable)], check=True, capture_output=True)
                self.assertProblem("Contents/MacOS/Telegram", "Swift NWPathMonitor", "macOS Ventura")

    def test_framework_built_for_a_newer_macos_fails(self):
        self.make_app()
        self.shared_core(minimum="12.0")
        self.assertProblem("Contents/Frameworks/SharedCore.framework/Versions/A/SharedCore needs macOS 12.0 on x86_64")

    def test_runtime_library_built_for_a_newer_macos_names_its_loader(self):
        self.make_app()
        self.binary(self.frameworks / "libswiftCompatibilitySpan.dylib", "dylib", minimum="13.1", install_name="@rpath/libswiftCompatibilitySpan.dylib")
        self.shared_core(links=("@rpath/libswiftCore.dylib", "@rpath/libswiftAppKit.dylib", "@rpath/libswiftCompatibilitySpan.dylib"))
        self.assertProblem("Contents/Frameworks/libswiftCompatibilitySpan.dylib needs macOS 13.1 on x86_64", "loaded by Contents/Frameworks/SharedCore.framework/Versions/A/SharedCore")

    def test_absolute_system_swift_load_fails(self):
        self.make_app()
        self.shared_core(links=["/usr/lib/swift/libswiftCore.dylib"])
        self.assertProblem("SharedCore loads /usr/lib/swift/libswiftCore.dylib", "10.14.4")

    def test_missing_runtime_library_of_a_runtime_library_fails(self):
        self.make_app()
        (self.frameworks / "libswiftCoreData.dylib").unlink()
        self.assertProblem("@rpath/libswiftCoreData.dylib can't be found", "Contents/Frameworks/libswiftAppKit.dylib")

    def test_runtime_library_without_x86_64_fails(self):
        self.make_app()
        self.runtime("swiftCoreData", archs=("arm64",))
        self.assertProblem("Contents/Frameworks/libswiftCoreData.dylib has no x86_64 slice (arm64)", "loaded by Contents/Frameworks/libswiftAppKit.dylib")

    def test_extension_that_cannot_reach_the_app_frameworks_fails(self):
        self.make_app()
        self.extension(runpaths=APP_RUNPATHS)
        self.assertProblem(f"{SHARED_CORE} can't be found", "(searched Contents/PlugIns/TelegramShare.appex/Contents/Frameworks)", "TelegramShare.appex/Contents/MacOS/TelegramShare")

    def test_thin_x86_64_app_is_checked_before_and_after_thinning(self):
        self.make_app()
        output = self.root / "x86_64" / "Telegram.app"
        result = subprocess.run(["sh", str(THIN_APP), str(self.app), "x86_64", str(output)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout.count("x86_64 loading on macOS 10.13 verified"), 2, result.stdout)
        self.assertEqual(self.problems(output), [])

    def test_thinning_stops_before_copying_a_bundle_that_fails(self):
        self.make_app()
        self.shared_core(minimum="12.0")
        output = self.root / "x86_64" / "Telegram.app"
        result = subprocess.run(["sh", str(THIN_APP), str(self.app), "x86_64", str(output)], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("needs macOS 12.0", result.stderr)
        self.assertFalse(output.exists())
        arm64 = subprocess.run(["sh", str(THIN_APP), str(self.app), "arm64", str(self.root / "arm64" / "Telegram.app")], capture_output=True, text=True)
        self.assertEqual(arm64.returncode, 0, arm64.stdout + arm64.stderr)

    def test_verified_source_skips_only_source_scan(self):
        self.make_app()
        self.assertEqual(self.problems(), [])
        output = self.root / "x86_64" / "Telegram.app"
        env = dict(os.environ, TELEGRAM_VERIFIED_SOURCE_APP=str(self.app))
        result = subprocess.run(["bash", str(THIN_APP), str(self.app), "x86_64", str(output)], env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout.count("x86_64 loading on macOS 10.13 verified"), 1, result.stdout)
        self.shared_core(minimum="12.0")
        result = subprocess.run(["bash", str(THIN_APP), str(self.app), "x86_64", str(output)], env=env, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("needs macOS 12.0", result.stderr)

    def sign(self):
        with (self.frameworks / "SharedCore.framework/Versions/A/Resources/Info.plist").open("wb") as handle:
            plistlib.dump({"CFBundleExecutable": "SharedCore", "CFBundleIdentifier": "org.telegram.SharedCore", "CFBundlePackageType": "FMWK"}, handle)
        subprocess.run(["codesign", "--force", "--deep", "--sign", "-", str(self.app)], check=True, capture_output=True)

    def thin(self, arch, *mode):
        output = self.root / arch / "Telegram.app"
        if output.exists():
            shutil.rmtree(output)
        env = dict(os.environ, TELEGRAM_VERIFIED_SOURCE_APP=str(self.app))
        return output, subprocess.run(["sh", str(THIN_APP), str(self.app), arch, str(output), *mode], env=env, capture_output=True, text=True)

    def archs(self, path):
        return subprocess.run(["lipo", "-archs", str(path)], check=True, capture_output=True, text=True).stdout.split()

    def test_signed_thinning_keeps_the_signature_and_what_it_seals(self):
        self.make_app()
        self.sign()
        for arch in ("arm64", "x86_64"):
            with self.subTest(arch=arch):
                output, result = self.thin(arch, "signed")
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn("keeping its signature", result.stdout)
                self.assertEqual(self.archs(output / "Contents/MacOS/Telegram"), [arch])
                self.assertEqual(self.archs(output / "Contents/Frameworks/libswiftCore.dylib"), ["x86_64"])
                verified = subprocess.run(["codesign", "--verify", "--deep", "--strict", str(output)], capture_output=True, text=True)
                self.assertEqual(verified.returncode, 0, verified.stderr)

    def test_unsigned_thinning_still_leaves_the_x86_64_runtime_out_of_arm64(self):
        self.make_app()
        self.sign()
        output, result = self.thin("arm64")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse((output / "Contents/Frameworks/libswiftCore.dylib").exists())
        self.assertIn("3 x86_64-only Swift runtime libraries left out", result.stdout)

    def test_signed_thinning_stops_when_thinning_breaks_the_seal(self):
        self.make_app()
        self.binary(self.contents / "Resources/tool", "executable")
        self.sign()
        output, result = self.thin("arm64", "signed")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("does not keep its signature", result.stderr)

    def test_unknown_mode_is_refused(self):
        self.make_app()
        output, result = self.thin("arm64", "resigned")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("usage:", result.stderr)
        self.assertFalse(output.exists())

    def test_verified_source_path_must_match(self):
        self.make_app()
        output = self.root / "x86_64" / "Telegram.app"
        env = dict(os.environ, TELEGRAM_VERIFIED_SOURCE_APP=str(self.root / "another.app"))
        result = subprocess.run(["bash", str(THIN_APP), str(self.app), "x86_64", str(output)], env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout.count("x86_64 loading on macOS 10.13 verified"), 2, result.stdout)


if __name__ == "__main__":
    unittest.main()
