import re
import subprocess
import sys
import tempfile
import unittest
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


if __name__ == "__main__":
    unittest.main()
