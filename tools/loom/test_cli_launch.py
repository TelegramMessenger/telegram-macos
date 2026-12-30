import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import compiler
import drive
import layout_gate as gate


class NativeCliLaunchTests(unittest.TestCase):
    def test_partial_compiler_cache_is_repaired_even_if_cargo_reuses_its_output(self):
        for host in ("", "x86_64-unknown-linux-gnu"):
            env = {"CARGO_BUILD_TARGET": host} if host else {}
            with self.subTest(host=host), tempfile.TemporaryDirectory() as folder, patch.dict(os.environ, env, clear=True):
                build = Path(folder).resolve()
                target = build / "rust"
                program = target / host / "release" / ("loomc.exe" if os.name == "nt" else "loomc")
                program.parent.mkdir(parents=True)

                def cargo(manifest, directory):
                    self.assertEqual(directory, target)
                    if not program.exists():
                        program.write_bytes(b"compiler")
                        program.chmod(0o755)
                    return program

                def run(command, **kwargs):
                    if command[:2] == ["cargo", "clean"]:
                        self.assertEqual(command[command.index("--package") + 1], "loom-cli")
                        self.assertEqual(command[command.index("--target-dir") + 1], target)
                        if host:
                            self.assertEqual(command[command.index("--target") + 1], host)
                        program.unlink()
                    else:
                        self.assertEqual(command, [program, "help"])
                    return SimpleNamespace(returncode=0)

                args = "swift", build, "key", "help"
                with (
                    patch.object(subprocess, "check_output", return_value=host),
                    patch.object(subprocess, "run", side_effect=run) as launch,
                    patch.object(compiler, "build_compiler", side_effect=cargo) as rebuild,
                ):
                    self.assertEqual(compiler.main(*args), 0)
                    if host and os.name != "nt":
                        program.chmod(0o644)
                    else:
                        program.write_bytes(b"")
                    with patch.dict(os.environ, LOOM_CLI_NO_BUILD="1"):
                        self.assertEqual(compiler.main(*args), 3)
                    self.assertEqual((rebuild.call_count, launch.call_count), (1, 1))
                    self.assertEqual(compiler.main(*args), 0)
                    with patch.dict(os.environ, LOOM_CLI_NO_BUILD="1"):
                        self.assertEqual(compiler.main(*args), 0)
                    self.assertEqual((rebuild.call_count, launch.call_count), (3, 4))

    def test_telegram_commands_receive_the_repository_and_one_profile(self):
        for name in ("ast", "bench", "budget", "check", "contract-test", "docs", "find", "graph", "lsp",
                     "profile", "query", "run", "shot", "test", "tool", "tools", "tree", "validate"):
            with self.subTest(name=name):
                self.assertEqual(compiler.arguments([name], "root", "modules"), ([name, "--repo", "root"], True))
                supplied = [name, "--repo", "elsewhere", "--profile", "skin"]
                self.assertEqual(compiler.arguments(supplied, "root", "modules"), (supplied, False))
        self.assertEqual(compiler.arguments(["docs", "--prelude-telegram"], "root", "modules"),
                         (["docs", "--host-prelude", "--repo", "root"], True))

    def test_standalone_commands_and_compilation_keep_their_own_options(self):
        for name in ("new", "diff", "fuzz", "fuzz-run", "fuzz-input", "help", "--help", "-h", "record", "task", "previews"):
            self.assertEqual(compiler.arguments([name], "root", "modules"), ([name], False))
        self.assertEqual(compiler.arguments(["page.loom"], "root", "modules"),
                         (["page.loom", "--modules", "modules"], False))
        supplied = ["page.loom", "--host-prelude", "--modules", "custom"]
        self.assertEqual(compiler.arguments(supplied, "root", "modules"), (supplied, True))

    def prepare(self, directory):
        root = Path(directory)
        wrapper = root / "tools/loom/loom"
        wrapper.parent.mkdir(parents=True)
        wrapper.write_bytes(b'''#!/bin/bash
set -eu
case "$1" in
--print-bin-path) printf '%s\\n' 'fixture-cli' ;;
export-profile)
    test "$LOOM_SKIN_STRICT" = 1
    test -n "$LOOM_SKIN_SOURCE"
    printf '%s\\n' 'fixture prelude' > "$2/prelude.loom"
    printf '%s' 'icons' > "$2/icons.lvt" ;;
*) exit 9 ;;
esac
''')
        wrapper.chmod(0o755)
        screen = root / "packages/Example/Sources/Example/Loom/example.loom"
        screen.parent.mkdir(parents=True)
        screen.write_bytes(b'Text("hi")\n')
        strings = root / "Telegram-Mac/en.lproj/Localizable.strings"
        strings.parent.mkdir(parents=True)
        strings.write_bytes(b'')
        resources = root / "packages/LoomTelegram/Sources/LoomTelegram/Resources"
        (resources / "modules").mkdir(parents=True)
        (resources / "TelegramLibraries.json").write_bytes(b'{}')
        (resources / "modules/example.loom").write_bytes(b'Text("module")\n')
        target = root / "export folder"
        target.mkdir()
        return root, screen, target

    def test_driver_finds_a_screen_directly_in_sources_and_rejects_ambiguity(self):
        with tempfile.TemporaryDirectory() as directory:
            root, screen, target = self.prepare(directory)
            flat = root / "packages/Calls/Sources/Loom/example.loom"
            flat.parent.mkdir(parents=True)
            screen.rename(flat)
            with patch.object(drive, "root", root):
                args = SimpleNamespace(screen="example", language="en", skin="builtin")
                self.assertEqual(drive.telegram(args, target)[0], flat)
                shutil.copyfile(flat, screen)
                with self.assertRaisesRegex(ValueError, "found 2 matching documents"):
                    drive.telegram(args, target)

    def test_layout_gate_runs_native_wrapper(self):
        with tempfile.TemporaryDirectory(prefix="loom cli ") as directory:
            root, _, _ = self.prepare(directory)
            with patch.object(gate, "ROOT", root), patch.dict(os.environ, {k:v for k,v in os.environ.items() if k != "LOOM_BIN"}, clear=True):
                self.assertEqual(gate.loom_binary(), "fixture-cli")

    def test_skin_export_runs_native_wrapper(self):
        with tempfile.TemporaryDirectory(prefix="loom cli ") as directory:
            root, screen, target = self.prepare(directory)
            with patch.object(drive, "root", root), patch.dict(os.environ, {k:v for k,v in os.environ.items() if k != "LOOM_BIN"}, clear=True), patch.object(shutil, "which", side_effect=lambda name: None if name == "loomc-telegram" else original_which(name)):
                opened, args = drive.telegram(SimpleNamespace(screen="example", language="en", skin="tdesktop"), target)
            self.assertEqual(opened, screen)
            self.assertEqual((target / "prelude.loom").read_bytes(), b"fixture prelude\n")
            self.assertEqual((target / "modules/example.loom").read_bytes(), b'Text("module")\n')
            self.assertIn(target / "icons.lvt", args)

    def test_skin_explicit_binary_remains_direct(self):
        for explicit in (True, False):
            with self.subTest(explicit=explicit), tempfile.TemporaryDirectory() as directory:
                root, _, target = self.prepare(directory)
                cli = str(root / "bin/loomc-telegram")
                clean = {k:v for k,v in os.environ.items() if k != "LOOM_BIN"}
                if explicit:
                    clean["LOOM_BIN"] = cli
                with patch.object(drive, "root", root), patch.dict(os.environ, clean, clear=True), patch.object(shutil, "which", return_value=cli), patch.object(subprocess, "run") as run:
                    drive.telegram(SimpleNamespace(screen="example", language="en", skin="tdesktop"), target)
                self.assertEqual(run.call_args.args[0], [cli, "export-profile", target, "--prelude-telegram"])


original_which = shutil.which

if __name__ == "__main__":
    unittest.main()
