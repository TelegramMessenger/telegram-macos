import io
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from contextlib import ExitStack, redirect_stdout
from pathlib import Path
from unittest.mock import patch

import calls
import calls_windows


class CallsPreparationTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.output = Path(directory.name).resolve()
        for name in ("build/calls/CMakeFiles", "lib", "include", "sources/dir"):
            (self.output / name).mkdir(parents=True)
        self.library = self.output / "lib/codec.a"
        self.header = self.output / "include/codec.h"
        self.source = self.output / "sources/dir/codec.cc"
        for path in (self.library, self.header, self.source):
            path.write_bytes(b"same")
        for name in ("CMakeCache.txt", "build.ninja", "CMakeFiles/rules.ninja"):
            (self.output / "build/calls" / name).write_text("configured")
        calls.stamp.begin(self.output)

    def preparation(self, *, built=("codecs", "engine"), arch="x64", jobs=2, environment=None, extra=()):
        return calls.CallsPreparation(self.output, built, {"arch": arch, "jobs": jobs},
                                     {"PATH": "", "FEATURE": "1"} if environment is None else environment,
                                     ["codec.a"], (), extra)

    def test_only_fully_prepared_unfinished_calls_can_resume(self):
        state = self.preparation()
        self.assertFalse(state.matches())
        state.remember()
        self.assertTrue(state.matches())
        self.assertTrue(self.preparation(jobs=1).matches())
        (self.output / "lib" / sorted(state.products)[0]).write_bytes(b"new")
        (self.output / "build/native.o").write_bytes(b"new")
        self.assertTrue(state.matches())
        self.assertFalse(self.preparation(built=("", "engine")).matches())
        self.assertFalse(self.preparation(built=("new", "engine")).matches())
        self.assertFalse(self.preparation(built=("codecs", "new")).matches())
        self.assertFalse(self.preparation(arch="arm64").matches())
        self.assertFalse(self.preparation(environment={"PATH": "", "FEATURE": "2"}).matches())
        calls.stamp.finish(self.output, "codecs", "engine")
        self.assertFalse(state.matches())
        (self.output / calls.stamp.UNFINISHED).touch()
        self.assertFalse(state.matches())

    def test_changed_same_size_or_missing_prepared_files_and_new_headers(self):
        state = self.preparation()
        state.remember()
        for path in (self.header, self.source, self.library):
            with self.subTest(path=path):
                original = path.stat()
                path.write_bytes(b"edit")
                os.utime(path, ns=(original.st_atime_ns, original.st_mtime_ns))
                self.assertFalse(state.matches())
                path.unlink()
                self.assertFalse(state.matches())
                path.write_bytes(b"same")
                self.assertTrue(state.matches())
        (self.output / "include/new.h").write_text("new")
        self.assertFalse(state.matches())

    def test_unknown_libraries_and_changed_configuration_are_not_reused(self):
        state = self.preparation()
        state.remember()
        stray = self.output / "lib/third.lib"
        stray.write_bytes(b"extra")
        self.assertFalse(state.matches())
        stray.unlink()
        self.assertTrue(state.matches())
        for name in ("CMakeCache.txt", "build.ninja", "CMakeFiles/rules.ninja"):
            path = self.output / "build/calls" / name
            path.write_text("different flags")
            self.assertFalse(state.matches())
            path.write_text("configured")
            self.assertTrue(state.matches())
        generated = self.output / "lib" / sorted(state.products)[0]
        generated.write_bytes(b"stale native output")
        self.assertTrue(state.resume(lambda: self.assertFalse(generated.exists())))

    def test_recipe_compilers_and_archivers_belong_to_the_windows_key(self):
        needed = set(calls_windows.compilers("vpx", self.output).values())
        self.assertLessEqual(needed | {"llvm-nm", "llvm-ranlib", "cl", "link", "rc"}, set(calls_windows.PREPARATION_TOOLS))

    def test_failed_cmake_configure_never_checkpoints_the_preparation(self):
        for module in (calls, calls_windows):
            with self.subTest(module=module.__name__):
                state = self.preparation()
                with patch.object(module, "run", side_effect=subprocess.CalledProcessError(1, "cmake")):
                    with self.assertRaises(subprocess.CalledProcessError):
                        module.build_calls(self.output, {"arch": "x64", "toolchain": "-G Ninja", "jobs": 1}, {}, state)
                self.assertFalse(state.matches())

    def test_failure_of_resumed_build_requests_clean_retry(self):
        state = self.preparation()
        state.remember()
        def fail():
            raise SystemExit("native check failed")
        with self.assertRaisesRegex(SystemExit, "native check failed"):
            state.resume(fail)
        self.assertTrue(state.record.is_file())
        self.assertFalse(state.resume(fail))

    def test_preparation_cannot_be_reused_at_another_output(self):
        state = self.preparation()
        state.remember()
        with tempfile.TemporaryDirectory() as directory:
            other = Path(directory) / "moved"
            shutil.copytree(self.output, other)
            moved = calls.CallsPreparation(other, state.built, state.known, state.environment,
                                          state.libraries, state.tools)
            self.assertFalse(moved.matches())

    @unittest.skipIf(os.name == "nt", "the Linux builder publishes headers as links")
    def test_linked_header_directory_is_checked_by_content(self):
        headers = self.output / "build/codec-headers"
        headers.mkdir()
        (headers / "opus.h").write_bytes(b"one")
        (self.output / "include/codec").symlink_to(headers, target_is_directory=True)
        state = self.preparation()
        state.remember()
        self.assertTrue(state.matches())
        (headers / "opus.h").write_bytes(b"two")
        self.assertFalse(state.matches())

    def test_resume_requires_the_original_output_directories(self):
        state = self.preparation()
        product = self.output / "lib" / sorted(state.products)[0]
        product.write_bytes(b"product")
        probe = self.output / "build/calls/probe.exe"
        probe.write_bytes(b"probe")
        state.remember()
        self.assertTrue(state.matches())
        for name in ("lib", "build/calls/CMakeFiles", "build/calls", "build", "."):
            with self.subTest(name=name), tempfile.TemporaryDirectory() as other:
                folder = self.output / name
                saved = Path(other).resolve() / "original"
                folder.rename(saved)
                try:
                    if os.name == "nt":
                        subprocess.run(["cmd", "/d", "/c", "mklink", "/J", str(folder), str(saved)], check=True)
                    else:
                        folder.symlink_to(saved, target_is_directory=True)
                    self.assertFalse(state.matches())
                    self.assertFalse(state.resume(self.fail))
                    self.assertEqual(product.read_bytes(), b"product")
                    self.assertEqual(probe.read_bytes(), b"probe")
                finally:
                    if os.name == "nt" and folder.exists():
                        folder.rmdir()
                    elif folder.is_symlink():
                        folder.unlink()
                    saved.rename(folder)
        self.assertTrue(state.matches())

    def test_toolchain_and_extra_input(self):
        tool = self.output / "compiler"
        tool.write_bytes(b"compiler")
        state = self.preparation()
        state.tools = ["compiler"]
        with patch("shutil.which", return_value=str(tool)):
            state.remember()
            self.assertTrue(state.matches())
            previous = tool.stat()
            tool.write_bytes(b"COMPILER")
            os.utime(tool, ns=(previous.st_atime_ns, previous.st_mtime_ns))
            self.assertFalse(state.matches())
        state = self.preparation(extra=(tool,))
        state.remember()
        tool.write_bytes(b"new file")
        self.assertFalse(state.matches())

    def test_missing_unreadable_or_partial_checkpoint_falls_back(self):
        state = self.preparation()
        for data in (b"", b"123", b"0"*64, b"\xff"*64):
            state.record.write_bytes(data)
            self.assertFalse(state.matches())
        self.header.unlink()
        self.library.unlink()
        state.remember()
        self.assertFalse(state.matches())


class CallsRestartTests(unittest.TestCase):
    def attempt(self, module, output, *, interrupted=False, recipe_log, final_log, source="same"):
        windows = module is calls_windows
        def build(name, folder, known, environment):
            recipe_log.append(name)
            archives = (module.LIBRARIES[name].values() if windows else
                        (Path(file).name for file in module.ARCHIVES[name]))
            for archive in archives:
                (folder / "lib" / archive).write_bytes(name.encode())
        def prepare(folder, *unused):
            folder.mkdir()
            (folder / "module.cc").write_text(source)
        def headers(folder, **unused):
            (folder / "include").mkdir()
            (folder / "include/codec.h").write_text("header")
        def final(folder, known, environment, preparation=None):
            build = folder / "build/calls"
            (build / "CMakeFiles").mkdir(parents=True, exist_ok=True)
            for name in ("CMakeCache.txt", "build.ninja", "CMakeFiles/rules.ninja"):
                (build / name).write_text("configured")
            if preparation is not None:
                preparation.remember()
            obj = folder / "build/final.obj"
            final_log.append(obj.exists())
            obj.write_text("Ninja output")
            if interrupted:
                raise KeyboardInterrupt
            (folder / "lib/final.dll").write_text("linked")
        fake_zlib = output / "zlibstatic.lib"
        fake_zlib.write_bytes(b"system lib")
        args = ["calls_windows.py" if windows else "calls.py", str(output), "--arch", "x64", "--jobs", "1"]
        replacements = dict(digests=lambda *args: (source, "engine"), own_files=lambda *args: [],
                            clean_environment=lambda *args: {"PATH": ""}, check=lambda *args: None,
                            build=build, prepare=prepare, build_calls=final)
        if windows:
            replacements.update(copy_headers=headers, visual_studio=lambda *args: {}, zlib=lambda *args: fake_zlib,
                                swift_first=lambda path: path, pkg_config=lambda folder: "pkg-config")
        else:
            replacements.update(publish_headers=headers, values=lambda *args: {"arch": "x64", "formats": "same", "target": "x86_64-linux-gnu", "machine": "x86_64"})
        with ExitStack() as inputs, redirect_stdout(io.StringIO()):
            inputs.enter_context(patch.object(module.sys, "argv", args))
            inputs.enter_context(patch.object(module.sys, "platform", "win32" if windows else "linux"))
            inputs.enter_context(patch.dict(os.environ))
            for name, value in replacements.items():
                inputs.enter_context(patch.object(module, name, value))
            module.main()

    def test_both_builders_resume_only_the_final_stage_and_check_completed_result(self):
        for module in (calls, calls_windows):
            with self.subTest(module=module.__name__), tempfile.TemporaryDirectory() as folder:
                recipes, runs, output = [], [], Path(folder)
                with self.assertRaises(KeyboardInterrupt):
                    self.attempt(module, output, interrupted=True, recipe_log=recipes, final_log=runs)
                self.assertFalse((output / "x64/SHA256SUMS").exists())
                with self.assertRaises(KeyboardInterrupt):
                    self.attempt(module, output, interrupted=True, recipe_log=recipes, final_log=runs)
                self.attempt(module, output, recipe_log=recipes, final_log=runs)
                self.assertEqual(recipes, list(module.RECIPES))
                self.assertEqual(runs, [False, True, True])
                self.assertTrue(module.libraries_present(output / "x64"))
                self.assertFalse((output / "x64" / calls.stamp.UNFINISHED).exists())
                self.attempt(module, output, recipe_log=recipes, final_log=runs)
                self.assertEqual(runs, [False, True, True])

    def test_both_builders_restart_after_changed_inputs(self):
        for module in (calls, calls_windows):
            with self.subTest(module=module.__name__), tempfile.TemporaryDirectory() as folder:
                recipes, runs, output = [], [], Path(folder)
                with self.assertRaises(KeyboardInterrupt):
                    self.attempt(module, output, interrupted=True, recipe_log=recipes, final_log=runs)
                self.attempt(module, output, recipe_log=recipes, final_log=runs, source="changed")
                self.assertEqual(recipes, list(module.RECIPES) * 2)
                self.assertEqual(runs, [False, False])


if __name__ == "__main__":
    unittest.main()
