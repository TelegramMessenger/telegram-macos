import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from contextlib import ExitStack
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import calls
import calls_windows

MAKEFILE = """GENERATED=OpenSSLConfig.cmake crypto/buildinf.h \\
          crypto/der_gen.c crypto/der.h
libapps.lib: apps/lib/app.obj
libcrypto.lib: crypto\\aes\\aes_core.obj \\
               crypto\\libcrypto-lib-mem.obj
\tlib /out:libcrypto.lib
libssl.lib: ssl\\libssl-lib-s3_lib.obj crypto\\libcrypto-lib-mem.obj
"""
EXPORTS = """Export {
  Ordinal: 1
  Name: call_engine_call
  RVA: 0x1000
}
Export {
  Ordinal: 2
  Name: call_engine_group
  RVA: 0x2000
}
"""


class CallsWindowsTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def known(self):
        return {"jobs": 8, "output": "C:/out", "c": calls_windows.C_FLAGS, "pkgconfig": "C:/pkg-config", "source": "C:/source", "zlib": "C:/zlib"}

    def test_builds_the_libraries_of_linux(self):
        self.assertEqual(list(calls_windows.RECIPES), list(calls.RECIPES))
        self.assertEqual(list(calls_windows.LIBRARIES), list(calls.ARCHIVES))
        for name, archives in calls.ARCHIVES.items():
            self.assertLessEqual({f"lib{Path(target).stem}.a" for target in calls_windows.LIBRARIES[name].values()}, {Path(archive).name for archive in archives})

    def test_ffmpeg_reads_nothing_that_linux_does_not(self):
        lists = [" ".join(recipes["ffmpeg"]) for recipes in (calls.RECIPES, calls_windows.RECIPES)]
        linux, windows = ({(kind, name) for kind, names in re.findall(r"--enable-(\w+)=([\w,]+)", text.replace("{formats}", calls.ffmpeg_formats())) for name in names.split(",")} for text in lists)
        self.assertTrue(windows)
        self.assertLessEqual(windows, linux)

    def test_commands_are_complete(self):
        (self.folder / "makefile").write_text(MAKEFILE)
        for name in calls_windows.RECIPES:
            for group in calls_windows.commands(name, self.folder, self.known()):
                self.assertFalse([part for command in group for part in command if "{" in part or "None" in part], group)

    def test_objects_of_openssl_are_built_in_parts(self):
        self.assertEqual(calls_windows.openssl_objects(MAKEFILE), ["crypto\\aes\\aes_core.obj", "crypto\\libcrypto-lib-mem.obj", "ssl\\libssl-lib-s3_lib.obj"])
        many = " ".join(f"crypto\\a{index}.obj" for index in range(30))
        (self.folder / "makefile").write_text(f"GENERATED=crypto/der.h\nlibcrypto.lib: {many}\nlibssl.lib: ssl\\b.obj\n")
        parts = list(calls_windows.commands("openssl", self.folder, self.known()))[3]
        self.assertEqual([len(part) - 2 for part in parts], [12, 12, 7])

    def test_headers_of_openssl_are_generated_before_its_objects(self):
        (self.folder / "makefile").write_text(MAKEFILE)
        groups = list(calls_windows.commands("openssl", self.folder, self.known()))
        self.assertEqual(groups[2], [["nmake", "/nologo", "crypto/buildinf.h", "crypto/der.h"]])
        self.assertIn("crypto\\aes\\aes_core.obj", groups[3][0])

    def test_flags_of_the_caller_stay_out(self):
        studio = {"PATH": "C:\\bin", "INCLUDE": "C:\\sdk", "CL": "/Od", "CFLAGS": "-g", "MAKEFLAGS": "-n", "SECRET": "1", "SYSTEMROOT": "C:\\Windows"}
        with patch.object(calls_windows, "git_tools", return_value=Path("C:/Git/usr/bin")), patch.object(calls_windows, "unix_path", return_value="/c/perl"):
            environment = calls_windows.clean_environment(self.folder, studio)
        self.assertFalse({"CL", "CFLAGS", "MAKEFLAGS", "SECRET"} & set(environment))
        self.assertEqual(environment["INCLUDE"], "C:\\sdk")
        self.assertTrue(environment["PATH"].startswith("C:\\bin;"))

    @unittest.skipUnless(sys.platform == "win32", "drive letters")
    def test_perl_gets_a_path_without_a_colon(self):
        self.assertEqual(calls_windows.unix_path(Path("C:/a b/perl")), "/c/a b/perl")

    def test_names_the_missing_tools(self):
        with patch.object(calls_windows.shutil, "which", side_effect=lambda name, path: None if name in {"nasm", "make"} else name):
            with self.assertRaisesRegex(SystemExit, "put make, nasm on the PATH"):
                calls_windows.check("")

    def test_refuses_missing_submodules_and_other_commits(self):
        trees = {"tde2e": self.folder / "td"}
        with patch.dict(calls_windows.DOWNLOADS, {"opus": self.folder / "opus"}), patch.dict(calls_windows.TREES, trees), patch.object(calls_windows.shutil, "which", return_value="tool"), patch.object(calls_windows, "run") as run:
            run.return_value.stdout = " cb21 submodules/tg_owt (cb21)\n 15d8 submodules/tgcalls (15d8)\n"
            with self.assertRaisesRegex(SystemExit, "check out submodules/telegram-ios"):
                calls_windows.check("")
            (self.folder / "opus").mkdir()
            (self.folder / "td/tde2e").mkdir(parents=True)
            calls_windows.check("")
            for state in "+-":
                run.return_value.stdout = f" cb21 submodules/tg_owt (cb21)\n{state}15d8 submodules/tgcalls\n"
                with self.assertRaisesRegex(SystemExit, "git submodule update --init -- submodules/tg_owt submodules/tgcalls"):
                    calls_windows.check("")

    def test_a_failed_library_names_its_log(self):
        (self.folder / "source").mkdir()
        (self.folder / "build").mkdir()
        failed = subprocess.CompletedProcess([], 1, b"no compiler\n")
        with patch.dict(calls_windows.TREES, {"dav1d": self.folder / "source"}), patch.object(calls_windows.subprocess, "run", return_value=failed):
            with self.assertRaisesRegex(SystemExit, "dav1d failed, see .*dav1d.log$"):
                calls_windows.build("dav1d", self.folder, self.known(), {"PATH": ""})
        self.assertEqual((self.folder / "build/dav1d.log").read_bytes(), b"no compiler\n")

    def test_only_headers_are_kept_beside_the_library(self):
        for name, target in calls_windows.HEADERS.items():
            path = self.folder / "build" / target
            if name.endswith(".h"):
                path.parent.mkdir(parents=True, exist_ok=True)
                path.touch()
            else:
                path.mkdir(parents=True, exist_ok=True)
                (path / "a.h").touch()
                (path / "a.c").touch()
        calls_windows.copy_headers(self.folder)
        self.assertTrue((self.folder / "include/openssl/a.h").is_file())
        self.assertTrue((self.folder / "include/jconfig.h").is_file())
        self.assertFalse(list((self.folder / "include").rglob("*.c")))

    def test_the_shell_script_has_no_windows_line_ends(self):
        (self.folder / "windows").mkdir()
        (self.folder / "build").mkdir()
        (self.folder / "windows/pkg-config").write_bytes(b"#!/bin/sh\r\nexit 0\r\n")
        with patch.object(calls_windows, "WINDOWS", self.folder / "windows"):
            path = calls_windows.pkg_config(self.folder)
        self.assertEqual(Path(path).read_bytes(), b"#!/bin/sh\nexit 0\n")

    def test_reads_the_exported_names(self):
        self.assertEqual(calls_windows.exports(EXPORTS), ["call_engine_call", "call_engine_group"])

    def test_refuses_foreign_exports_and_paths_of_the_machine(self):
        (self.folder / "lib").mkdir()
        library = self.folder / "lib/call_engine.dll"
        library.write_bytes(b"build/opus/celt.c")
        with patch.object(calls_windows, "run") as run:
            run.return_value.stdout = EXPORTS
            calls_windows.check_library(self.folder, "call_engine", {})
            library.write_bytes(str(self.folder / "opus/celt.c").encode())
            with self.assertRaisesRegex(SystemExit, "call_engine.dll has paths of this machine"):
                calls_windows.check_library(self.folder, "call_engine", {})
            for exported, problem in ((EXPORTS.replace("call_engine_group", "SSL_new"), "exports SSL_new"), ("", "exports nothing")):
                run.return_value.stdout = exported
                with self.assertRaisesRegex(SystemExit, problem):
                    calls_windows.check_library(self.folder, "call_engine", {})


    def test_arm64_recipes_keep_the_same_inputs_and_formats(self):
        arm64 = calls_windows.recipes("arm64")
        self.assertEqual(list(arm64), list(calls.RECIPES))
        self.assertEqual(calls_windows.recipes("x64"), calls_windows.RECIPES)
        self.assertIn("VC-WIN64-CLANGASM-ARM", arm64["openssl"][0])
        self.assertIn("-DOPUS_MAY_HAVE_NEON=OFF", arm64["opus"][0])
        self.assertIn("-DOPUS_PRESUME_NEON=ON", arm64["opus"][0])
        self.assertIn("/DOPUS_ARM_MAY_HAVE_NEON_INTR", arm64["opus"][0])
        self.assertIn("--target=arm64-win64-gcc", arm64["vpx"][0])
        self.assertNotIn("nasm", " ".join(arm64["vpx"]))
        self.assertNotIn("float_control_word", " ".join(arm64["vpx"]))
        self.assertIn("--arch=aarch64", arm64["ffmpeg"][0])
        self.assertEqual(set(re.findall(r"--(?:enable|disable)-[\w=,-]+", " ".join(arm64["ffmpeg"]))),
                         set(re.findall(r"--(?:enable|disable)-[\w=,-]+", " ".join(calls_windows.RECIPES["ffmpeg"]))))
        for name in ("openh264", "dav1d", "jpeg", "tde2e"):
            self.assertEqual(arm64[name], calls_windows.RECIPES[name])

    def test_arm64_commands_select_arm64_not_x64(self):
        (self.folder / "makefile").write_text(MAKEFILE)
        groups = {name: list(calls_windows.commands(name, self.folder, self.known() | {"arch": "arm64"}))
                  for name in calls_windows.RECIPES}
        self.assertEqual(groups["openssl"][0][0][2], "VC-WIN64-CLANGASM-ARM")
        self.assertEqual(groups["openssl"][1], [["nmake", "/nologo", "build_generated"]])
        self.assertEqual(groups["openssl"][2], [["nmake", "/nologo", "crypto/buildinf.h", "crypto/der.h"]])
        self.assertIn("crypto\\aes\\aes_core.obj", groups["openssl"][3][0])
        self.assertIn("-DOPUS_PRESUME_NEON=ON", groups["opus"][0][0])
        self.assertIn("--target=arm64-win64-gcc", groups["vpx"][0][0])
        self.assertEqual(len(groups["vpx"]), 2)
        self.assertIn("--arch=aarch64", groups["ffmpeg"][0][0])
        self.assertFalse([part for commands in groups.values() for group in commands for command in group for part in command if "{" in part or "None" in part])

    def test_only_x64_needs_nasm(self):
        self.assertEqual(calls_windows.compilers("vpx", self.folder)["AS"], "nasm")
        self.assertNotIn("AS", calls_windows.compilers("vpx", self.folder, "arm64"))
        (self.folder / "opus").mkdir()
        (self.folder / "td/tde2e").mkdir(parents=True)
        with patch.dict(calls_windows.DOWNLOADS, {"opus": self.folder / "opus"}), patch.dict(calls_windows.TREES, {"tde2e": self.folder / "td"}), patch.object(calls_windows.shutil, "which", side_effect=lambda name, path: None if name == "nasm" else name), patch.object(calls_windows, "run") as run:
            run.return_value.stdout = " cb21 submodules/tg_owt (cb21)\n 15d8 submodules/tgcalls (15d8)\n"
            calls_windows.check("", "arm64")
            with self.assertRaisesRegex(SystemExit, "put nasm on the PATH"):
                calls_windows.check("", "x64")

    def test_selects_the_native_visual_studio_environment(self):
        for arch, expected in (("x64", 'vcvars64.bat" >nul'), ("arm64", 'vcvarsall.bat" arm64 >nul')):
            found = subprocess.CompletedProcess([], 0, "C:/VS\n")
            environment = subprocess.CompletedProcess([], 0, "PATH=C:/bin\r\n".encode("utf-16-le"))
            with patch.object(Path, "is_file", return_value=True), patch.object(calls_windows.subprocess, "run", side_effect=[found, environment]) as run:
                self.assertEqual(calls_windows.visual_studio(arch), {"PATH": "C:/bin"})
                self.assertIn(expected, run.call_args.args[0])
        root = self.folder / "VS/VC/Tools/MSVC/14.44.35207"
        compiler = root / "bin/HostARM64/ARM64/cl.exe"
        studio = f"PATH=C:/bin\r\nVCTOOLSVERSION=14.44.35207\r\nVCToolsInstallDir={root}\r\n"
        found = subprocess.CompletedProcess([], 0, str(self.folder / "VS"))
        selected = subprocess.CompletedProcess([], 0, studio.encode("utf-16-le"))
        with patch.object(Path, "is_file", return_value=True), patch.object(calls_windows.subprocess, "run", side_effect=[found, selected]) as run, patch.object(calls_windows.shutil, "which", return_value=str(compiler)):
            self.assertEqual(calls_windows.visual_studio("arm64", "14.44")["VCTOOLSVERSION"], "14.44.35207")
            self.assertIn('vcvarsall.bat" arm64 -vcvars_ver=14.44 >nul', run.call_args.args[0])
        with patch.object(Path, "is_file", return_value=True), patch.object(calls_windows.subprocess, "run", side_effect=[found, selected]), patch.object(calls_windows.shutil, "which", return_value=str(compiler)):
            self.assertEqual(calls_windows.visual_studio("arm64", "14.44.35207")["VCTOOLSVERSION"], "14.44.35207")
        with patch.object(Path, "is_file", return_value=True), patch.object(calls_windows.subprocess, "run", side_effect=[found, selected]):
            with self.assertRaisesRegex(SystemExit, "not 14.52"):
                calls_windows.visual_studio("arm64", "14.52")
        with patch.object(Path, "is_file", return_value=True), patch.object(calls_windows.subprocess, "run", side_effect=[found, selected]), patch.object(calls_windows.shutil, "which", return_value=str(root / "bin/Hostx64/arm64/cl.exe")):
            with self.assertRaisesRegex(SystemExit, "did not select the native ARM64 compiler"):
                calls_windows.visual_studio("arm64", "14.44")
        for arch, version in (("x64", "14.44"), ("arm64", "14.44 & echo bad"), ("arm64", "14.44x")):
            with patch.object(calls_windows.subprocess, "run") as run:
                with self.assertRaisesRegex(SystemExit, "numeric Visual Studio toolset version"):
                    calls_windows.visual_studio(arch, version)
                run.assert_not_called()
        failed = subprocess.CalledProcessError(1, "vcvarsall")
        with patch.object(Path, "is_file", return_value=True), patch.object(calls_windows.subprocess, "run", side_effect=[found, failed]):
            with self.assertRaisesRegex(SystemExit, "cannot select ARM64 MSVC 14.44"):
                calls_windows.visual_studio("arm64", "14.44")
        for args, selected_args in ((["--arch", "arm64", "--msvc-version", "14.44.35207"], ("arm64", "14.44.35207")),
                                     (["--arch", "arm64"], ("arm64",)), ([], ("x64",)), (["--arch", "x64"], ("x64",))):
            with patch.object(sys, "argv", ["calls_windows.py", str(self.folder), *args]), patch.object(sys, "platform", "win32"), patch.object(calls_windows.platform, "machine", return_value="ARM64"), patch.object(calls_windows, "check_arm64_image"), patch.object(calls_windows, "visual_studio", side_effect=RuntimeError("selection witness")) as visual:
                with self.assertRaisesRegex(RuntimeError, "selection witness"):
                    calls_windows.main()
                visual.assert_called_once_with(*selected_args)
        with patch.object(sys, "argv", ["calls_windows.py", str(self.folder), "--msvc-version", "14.44"]), patch.object(calls_windows, "visual_studio") as visual:
            with self.assertRaises(SystemExit) as error:
                calls_windows.main()
            self.assertEqual(error.exception.code, 2)
            visual.assert_not_called()

    def test_x64_uses_the_swift_compilers_before_building(self):
        swift = self.folder / "Swift Tools/Toolchains/Swift/usr/bin"
        studio = self.folder / "Visual Studio"
        sdk = self.folder / "Swift Tools/Platforms"
        relative = "Windows.platform/Developer/SDKs/Windows.sdk/usr/lib/swift_static/windows"
        for folder, tools in ((swift, ["swiftc", "clang", "clang-cl"]), (studio, ["clang", "clang-cl", "git", "cl", "sh", "perl"])):
            folder.mkdir(parents=True)
            for name in tools:
                (folder / (name + ".exe")).touch()
        library = sdk / "current" / relative / "x86_64/zlibstatic.lib"
        library.parent.mkdir(parents=True)
        library.write_bytes(b"x64")
        path = os.pathsep.join(map(str, (studio, swift)))

        def which(name, path):
            return next((str(tool) for entry in path.split(os.pathsep) if (tool := Path(entry, name + ".exe")).is_file()), None)

        def attempt(*args, original=str(swift), env=path, valid=False, local=()):
            def lookup(name, path):
                return os.path.join(".", name + ".exe") if name in local else which(name, path)

            output = Path(tempfile.mkdtemp(dir=self.folder)) / ("arm64" if "arm64" in args else "x64")
            with ExitStack() as stack:
                stack.enter_context(patch.dict(os.environ, PATH=original))
                stack.enter_context(patch.object(sys, "platform", "win32"))
                stack.enter_context(patch.object(sys, "argv", ["calls_windows.py", str(output.parent), *args]))
                stack.enter_context(patch.object(calls_windows.platform, "machine", return_value="ARM64"))
                stack.enter_context(patch.object(calls_windows.shutil, "which", side_effect=lookup))
                stack.enter_context(patch.object(calls_windows, "clean_environment", return_value={"PATH": env}))
                for name in ("visual_studio", "check_arm64_image", "check_arm64_compilers", "prepare", "copy_headers", "build_calls"):
                    stack.enter_context(patch.object(calls_windows, name))
                check = stack.enter_context(patch.object(calls_windows, "check"))
                build = stack.enter_context(patch.object(calls_windows, "build"))
                if not valid:
                    with self.assertRaises(SystemExit):
                        calls_windows.main()
                    self.assertFalse(output.exists())
                    build.assert_not_called()
                    if "arm64" not in args:
                        check.assert_not_called()
                    return
                calls_windows.main()
                actual = check.call_args.args[0]
                self.assertEqual(os.environ["PATH"], actual)
                self.assertEqual(build.call_args.args[3]["PATH"], actual)
                for name in ("clang", "clang-cl"):
                    self.assertEqual(Path(which(name, actual)).resolve(), (swift / (name + ".exe")).resolve())
                self.assertEqual((output / "lib/zlibstatic.lib").read_bytes(), b"x64")
                shutil.rmtree(output)
                return actual

        attempt(valid=True)
        working = os.pathsep.join(map(str, (swift, studio)))
        self.assertEqual(attempt("--arch", "x64", env=working, valid=True), working)
        denied = self.folder / "locked"
        checks = []
        stat = os.stat
        def guarded_stat(file, *args, **kwargs):
            if isinstance(file, (str, Path)) and Path(file) == denied / "swiftc.exe":
                checks.append(file)
                raise PermissionError("locked")
            return stat(file, *args, **kwargs)
        with patch.object(Path, "stat", guarded_stat), patch.object(os, "stat", guarded_stat):
            for env in (working, path):
                with self.subTest(unneeded_tail=env):
                    checks.clear()
                    extended = env + os.pathsep + str(denied)
                    actual = attempt(original=extended, env=extended, valid=True)
                    if env == working:
                        self.assertEqual(actual, extended)
                    self.assertEqual(checks, [])
            with self.subTest(inaccessible_first=True):
                extended = str(denied) + os.pathsep + path
                attempt(original=extended, env=extended, valid=True)
        for name in ("cl", "git", "sh", "perl"):
            collision = swift / (name + ".exe")
            collision.touch()
            attempt()
            with self.subTest(masked=name):
                attempt(local=(name,))
            collision.unlink()
            attempt(local=(name,), valid=True)
        with patch.dict(os.environ, PATHEXT=".exe;.cmd"), self.subTest(case="local tool masks a different extension"):
            (swift / "git.cmd").touch()
            attempt(local=("git",))
            (swift / "git.cmd").unlink()
        local_pair = ("clang", "clang-cl")
        resolve = Path.resolve
        def follow(p, *args, **kwargs):
            if not p.is_absolute() and p.stem in local_pair:
                return resolve(swift / p.name)
            return resolve(p, *args, **kwargs)
        with patch.object(Path, "resolve", follow), self.subTest(case="local links to both Swift compilers"):
            attempt(local=local_pair)
        for item in (swift, swift / "clang.exe"):
            resolve = Path.resolve
            with patch.object(Path, "resolve", lambda p, *a, **k: calls_windows.REPO / item.name if p == item else resolve(p, *a, **k)):
                attempt()
        for source in ("", ".", "relative"):
            attempt(original=source)
        alias = self.folder / "cwd"
        resolve = Path.resolve
        with patch.object(Path, "cwd", return_value=alias), patch.object(Path, "resolve", lambda p, *a, **k: swift.resolve() if p == alias else resolve(p, *a, **k)):
            with self.subTest(case="current directory through a junction"):
                attempt()
        same = Path.samefile
        def same_folder(left, right):
            return {left, right} == {calls_windows.REPO, sdk.parent.resolve()} or same(left, right)
        with patch.object(Path, "samefile", same_folder), self.subTest(case="repository alias"):
            attempt()
        with patch.object(Path, "samefile", side_effect=OSError), self.subTest(case="inaccessible parent"):
            attempt()
        if os.name == "nt":
            with patch.object(calls_windows, "REPO", Path("//?/" + sdk.parent.resolve().as_posix())):
                attempt()
        fragment = os.pathsep.join(['"first', str(swift), 'last"'])
        for source in (fragment, fragment[:-1]):
            with self.subTest(case=source):
                attempt(original=source)
        attempt(original=fragment + os.pathsep + str(swift), valid=True)
        incomplete = self.folder / "other"
        incomplete.mkdir()
        (incomplete / "swiftc.exe").touch()
        installs = os.pathsep.join(map(str, (incomplete, swift)))
        attempt(original=installs)
        (incomplete / "clang-cl.exe").touch()
        with self.subTest(case="mixed compilers"):
            attempt(original=installs, env=installs)
        self.assertEqual(attempt(original=installs, env=working, valid=True), working)
        (swift / "clang-cl.exe").unlink()
        attempt()
        (swift / "clang-cl.exe").touch()
        library.unlink()
        arm = library.parent.parent / "aarch64/zlibstatic.lib"
        arm.parent.mkdir()
        arm.write_bytes(b"arm")
        attempt()
        arm.unlink()
        for candidate in (library, arm):
            candidate.mkdir()
            old = sdk / "before" / candidate.relative_to(sdk / "current")
            old.parent.mkdir(parents=True)
            old.write_bytes(b"old")
        attempt()
        attempt("--arch", "arm64", env=working)

    def test_selects_zlib_for_the_requested_architecture(self):
        clang = self.folder / "Toolchains/Swift/usr/bin/clang.exe"
        base = self.folder / "Platforms/Swift/Windows.platform/Developer/SDKs/Windows.sdk/usr/lib/swift_static/windows"
        for name in ("x86_64", "aarch64"):
            (base / name).mkdir(parents=True)
            (base / name / "zlibstatic.lib").write_text(name)
        clang.parent.mkdir(parents=True)
        clang.touch()
        with patch.object(calls_windows.shutil, "which", return_value=str(clang)):
            x64 = base / "x86_64/zlibstatic.lib"
            arm64 = base / "aarch64/zlibstatic.lib"
            selected_x64 = calls_windows.zlib("")
            selected_arm64 = calls_windows.zlib("", "arm64")
            self.assertEqual(selected_x64, x64.resolve(strict=True))
            self.assertEqual(selected_arm64, arm64.resolve(strict=True))
            self.assertTrue(selected_x64.samefile(x64))
            self.assertTrue(selected_arm64.samefile(arm64))
            self.assertEqual(selected_x64.read_text(), "x86_64")
            self.assertEqual(selected_arm64.read_text(), "aarch64")
            (base / "aarch64/zlibstatic.lib").unlink()
            with self.assertRaisesRegex(SystemExit, "no zlibstatic.lib"):
                calls_windows.zlib("", "arm64")

    def test_rejects_emulated_x64_and_arm64ec_images(self):
        image = self.folder / "probe.exe"
        header = bytearray(64)
        header[:2] = b"MZ"
        header[60:64] = (96).to_bytes(4, "little")
        for machine in (0xAA64, 0x8664, 0xA641, 0x014C):
            image.write_bytes(header + bytes(32) + b"PE\0\0" + machine.to_bytes(2, "little"))
            if machine == 0xAA64:
                calls_windows.check_arm64_image(image)
            else:
                with self.assertRaisesRegex(SystemExit, "not a native ARM64 PE image"):
                    calls_windows.check_arm64_image(image)
        image.write_bytes(b"MZ")
        with self.assertRaisesRegex(SystemExit, "not a native ARM64 PE image"):
            calls_windows.check_arm64_image(image)

    def test_rejects_mixed_clang_targets_before_building(self):
        for plain, cl, success in (("aarch64-pc-windows-msvc", "aarch64-pc-windows-msvc", True),
                                   ("arm64-pc-windows-msvc", "aarch64-pc-windows-msvc19.44", True),
                                   ("x86_64-pc-windows-msvc", "aarch64-pc-windows-msvc", False),
                                   ("aarch64-pc-windows-msvc", "x86_64-pc-windows-msvc", False),
                                   ("aarch64-linux-gnu", "aarch64-pc-windows-msvc", False)):
            results = [subprocess.CompletedProcess([], 0, plain + "\n"), subprocess.CompletedProcess([], 0, "clang version 22\nTarget: " + cl + "\n")]
            with patch.object(calls_windows, "run", side_effect=results), patch.object(calls_windows.shutil, "which", side_effect=lambda name, path: str(self.folder / "swift" / name)):
                if success:
                    calls_windows.check_arm64_compilers({"PATH": "C:/bin"})
                else:
                    with self.assertRaisesRegex(SystemExit, "native ARM64 Swift clang and clang-cl"):
                        calls_windows.check_arm64_compilers({"PATH": "C:/bin"})
        with patch.object(calls_windows.shutil, "which", side_effect=lambda name, path: str(self.folder / name / name)), patch.object(calls_windows, "run") as run:
            with self.assertRaisesRegex(SystemExit, "same ARM64 Swift toolchain"):
                calls_windows.check_arm64_compilers({"PATH": "C:/bin"})
            run.assert_not_called()

    def test_all_arm64_dlls_and_probes_are_checked_before_running(self):
        events = []
        def run(*command, **options):
            events.append(command)
        def image(path):
            events.append(("image", path.name))
        with patch.object(calls_windows, "run", side_effect=run), patch.object(calls_windows, "check_library"), patch.object(calls_windows, "check_arm64_image", side_effect=image):
            calls_windows.build_calls(self.folder, self.known() | {"arch": "arm64"}, {"PATH": "C:/bin"})
        self.assertIn("-DCALLS_ARCH=arm64", events[0])
        self.assertEqual(events[2:-1], [("image", name) for name in ("call_engine.dll", "call_parts.dll", "probe.exe", "engine_probe.exe", "group_probe.exe")])
        self.assertEqual(events[-1][-1], "check")
        with patch.object(calls_windows, "run") as run, patch.object(calls_windows, "check_library"), patch.object(calls_windows, "check_arm64_image", side_effect=SystemExit("wrong architecture")):
            with self.assertRaisesRegex(SystemExit, "wrong architecture"):
                calls_windows.build_calls(self.folder, self.known() | {"arch": "arm64"}, {"PATH": "C:/bin"})
            self.assertEqual(run.call_count, 2)
        with patch.object(calls_windows, "run") as run, patch.object(calls_windows, "check_library"), patch.object(calls_windows, "check_arm64_image") as image:
            calls_windows.build_calls(self.folder, self.known(), {"PATH": "C:/bin"})
            self.assertNotIn("-DCALLS_ARCH=arm64", run.call_args_list[0].args)
            image.assert_not_called()


if __name__ == "__main__":
    unittest.main()
