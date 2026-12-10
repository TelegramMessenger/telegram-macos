from difflib import unified_diff
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
MTPROTO_PROJECT = Path("core-xprojects/mtproto-engine/MTProtoEngine.xcodeproj/project.pbxproj")


def write(path, contents, executable=False):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(contents)
    if executable:
        path.chmod(0o755)
    return path


class TemporaryTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="telegram build setup ")
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.environment = dict(os.environ, PATH=f"{self.bin}{os.pathsep}{os.environ['PATH']}")

    def run_script(self, name, *arguments):
        return subprocess.run(
            ["bash", str(self.root / "scripts" / name), *arguments],
            env=self.environment,
            capture_output=True,
            text=True,
        )

    def copy_script(self, name):
        destination = self.root / "scripts" / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / "scripts" / name, destination)


class SetupTests(TemporaryTest):
    def setUp(self):
        super().setUp()
        self.copy_script("setup_build_env.sh")
        self.environment.pop("DEVELOPER_DIR", None)
        sdk = self.root / "MacOSX.sdk"
        sdk.mkdir()
        self.environment["BUILD_SETUP_SDK"] = str(sdk)
        self.command_log = self.root / "commands"
        self.environment["BUILD_SETUP_COMMAND_LOG"] = str(self.command_log)
        write(
            self.bin / "uname",
            '#!/bin/sh\ncase "$1" in -s) echo Darwin;; -m) echo x86_64;; *) exit 1;; esac\n',
            executable=True,
        )
        write(
            self.bin / "brew",
            '#!/bin/sh\nprintf "brew %s\\n" "$*" >> "$BUILD_SETUP_COMMAND_LOG"\n'
            'if [ "$1" = "--version" ]; then echo "Homebrew fixture"; fi\n',
            executable=True,
        )
        write(
            self.bin / "git",
            '#!/bin/sh\nprintf "git %s\\n" "$*" >> "$BUILD_SETUP_COMMAND_LOG"\n'
            'exit "${BUILD_SETUP_GIT_EXIT_CODE:-0}"\n',
            executable=True,
        )
        write(
            self.bin / "xcode-select",
            '#!/bin/sh\necho /Applications/Xcode.app/Contents/Developer\n',
            executable=True,
        )
        write(self.bin / "xcodebuild", '#!/bin/sh\necho "Xcode fixture"\n', executable=True)
        write(
            self.bin / "xcrun",
            '#!/bin/sh\n[ "$*" = "--sdk macosx --show-sdk-path" ] || exit 1\n'
            'printf "sdk %s\\n" "$DEVELOPER_DIR" >> "$BUILD_SETUP_COMMAND_LOG"\n'
            'echo "$BUILD_SETUP_SDK"\n',
            executable=True,
        )
        write(
            self.root / "scripts/configure_frameworks.sh",
            '#!/bin/sh\nprintf "frameworks %s\\n" "$DEVELOPER_DIR" >> "$BUILD_SETUP_COMMAND_LOG"\n',
        )

    def test_preparation_installs_build_tools_without_homebrew_openssl(self):
        result = self.run_script("setup_build_env.sh")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        commands = self.command_log.read_text().splitlines()
        installs = [line.split()[2:] for line in commands if line.startswith("brew install ")]
        self.assertEqual(len(installs), 1)
        self.assertTrue({"cmake", "ninja", "meson", "nasm", "yasm"}.issubset(installs[0]))
        self.assertFalse(any(package.startswith("openssl") for package in installs[0]))
        git_command = next(command for command in commands if command.startswith("git "))
        self.assertIn("url.https://github.com/.insteadOf=git@github.com:", git_command)
        self.assertNotIn("gitlab.com/.insteadOf", git_command)
        self.assertIn("submodule.submodules/telegram-ios.url=https://github.com/TelegramMessenger/Telegram-iOS.git", git_command)
        self.assertIn("submodule update --init --recursive", git_command)
        self.assertIn("sdk /Applications/Xcode.app/Contents/Developer", commands)
        self.assertIn("Environment ready.", result.stdout)

    def test_frameworks_and_sdk_use_selected_xcode(self):
        selected = str(self.root / "Xcode Beta.app/Contents/Developer")
        self.environment["DEVELOPER_DIR"] = selected
        result = self.run_script("setup_build_env.sh", "--build")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        commands = self.command_log.read_text().splitlines()
        self.assertIn(f"sdk {selected}", commands)
        self.assertIn(f"frameworks {selected}", commands)

    def test_missing_selected_sdk_fails_before_installing_or_building(self):
        self.environment["BUILD_SETUP_SDK"] = str(self.root / "missing")
        result = self.run_script("setup_build_env.sh", "--build")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("macOS SDK", result.stderr)
        self.assertFalse(any(command.startswith(("brew ", "frameworks ", "git ")) for command in self.command_log.read_text().splitlines()))

    def test_failed_submodules_stop_before_success_or_framework_build(self):
        self.environment["BUILD_SETUP_GIT_EXIT_CODE"] = "37"
        result = self.run_script("setup_build_env.sh", "--build")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Submodule initialization failed", result.stderr)
        self.assertNotIn("Environment ready.", result.stdout)
        self.assertFalse(any(command.startswith("frameworks ") for command in self.command_log.read_text().splitlines()))


class TelegramIOSPreparationTests(TemporaryTest):
    def setUp(self):
        super().setUp()
        self.copy_script("prepare-telegram-ios.sh")
        self.ios = self.root / "submodules/telegram-ios"
        self.postbox = write(self.ios / "submodules/Postbox/Sources/Postbox.swift", "original\n")
        self.account_manager = write(self.ios / "submodules/TelegramCore/Sources/AccountManager/AccountManagerImpl.swift", "private queue\n")
        self.legacy_dependency = '.package(name: "SSignalKit", path: "../../submodules/telegram-ios/submodules/SSignalKit")\n'
        self.fixed_dependency = '.package(name: "SSignalKit", path: "../SSignalKit")\n'
        self.managed_file = write(self.ios / "submodules/ManagedFile/Package.swift", self.legacy_dependency)
        subprocess.run(["git", "init", "-q", self.ios], check=True)
        self.engine = self.ios / "third-party/mtproto-engine"
        self.engine.mkdir(parents=True)
        subprocess.run(["git", "init", "-q", self.engine], check=True)
        subprocess.run(["git", "-C", self.engine, "-c", "user.name=Build Test", "-c", "user.email=build@example.invalid", "commit", "--allow-empty", "-qm", "engine fixture"], check=True)
        self.engine_revision = subprocess.check_output(["git", "-C", self.engine, "rev-parse", "HEAD"], text=True).strip()
        script = self.root / "scripts/prepare-telegram-ios.sh"
        script.write_text(script.read_text().replace("f2807beb89bc0d33dd4613a1d6297fa1096f7362", self.engine_revision))
        self.stage_sources()
        for name, source, before, after in [
            ("focus", self.postbox, "original\n", "focus\n"),
            ("macos", self.account_manager, "private queue\n", "public queue accessor\n"),
            ("managed-file", self.managed_file, self.legacy_dependency, self.fixed_dependency),
        ]:
            path = source.relative_to(self.ios).as_posix()
            patch = unified_diff([before], [after], "a/" + path, "b/" + path)
            write(self.root / f"scripts/telegram-ios-{name}.patch", "".join(patch))

    def stage_sources(self):
        subprocess.run(["git", "-C", self.ios, "add", "submodules"], check=True)

    def prepare(self, *arguments):
        result = self.run_script("prepare-telegram-ios.sh", *arguments)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_upgrade_preserves_local_edits_and_supports_reverse(self):
        unrelated = write(self.ios / "other.swift", "local\n")
        self.prepare()
        self.prepare()
        self.assertEqual(self.postbox.read_text(), "focus\n")
        self.assertEqual(self.managed_file.read_text(), self.fixed_dependency)
        self.assertEqual(self.account_manager.read_text(), "public queue accessor\n")
        self.prepare("--reverse")
        self.prepare("--reverse")
        self.assertEqual(self.postbox.read_text(), "original\n")
        self.assertEqual(self.managed_file.read_text(), self.legacy_dependency)
        self.assertEqual(unrelated.read_text(), "local\n")
        self.assertEqual(self.account_manager.read_text(), "private queue\n")

    def test_partially_prepared_checkout_converges_in_either_direction(self):
        sources = [
            (self.postbox, "original\n", "focus\n"),
            (self.managed_file, self.legacy_dependency, self.fixed_dependency),
            (self.account_manager, "private queue\n", "public queue accessor\n"),
        ]
        for arguments in [(), ("--reverse",)]:
            for prepared_mask in range(1 << len(sources)):
                with self.subTest(arguments=arguments, prepared_mask=prepared_mask):
                    for index, (path, original, prepared) in enumerate(sources):
                        path.write_text(prepared if prepared_mask & (1 << index) else original)
                    self.prepare(*arguments)
                    self.prepare(*arguments)
                    for path, original, prepared in sources:
                        self.assertEqual(path.read_text(), original if arguments else prepared)

    def advance_engine(self):
        subprocess.run(["git", "-C", self.engine, "-c", "user.name=Build Test", "-c", "user.email=build@example.invalid", "commit", "--allow-empty", "-qm", "other engine revision"], check=True)

    def test_preparation_selects_matching_engine_revision(self):
        self.advance_engine()
        self.prepare()
        head = subprocess.check_output(["git", "-C", self.engine, "rev-parse", "HEAD"], text=True).strip()
        self.assertEqual(head, self.engine_revision)

    def test_engine_local_changes_block_preparation_without_changing_sources(self):
        self.advance_engine()
        local = write(self.engine / "local.txt", "keep me\n")
        before = self.postbox.read_bytes(), self.account_manager.read_bytes()
        result = self.run_script("prepare-telegram-ios.sh")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Preserve local MTProto engine changes", result.stderr)
        self.assertEqual((self.postbox.read_bytes(), self.account_manager.read_bytes()), before)
        self.assertEqual(local.read_text(), "keep me\n")

    def test_missing_engine_blocks_forward_but_allows_reverse(self):
        self.prepare()
        shutil.rmtree(self.engine)
        result = self.run_script("prepare-telegram-ios.sh")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Initialize Telegram-iOS recursively", result.stderr)
        self.prepare("--reverse")
        self.assertEqual(self.postbox.read_text(), "original\n")
        self.assertEqual(self.account_manager.read_text(), "private queue\n")

    def test_upstreamed_focus_and_new_dependency_layout_survive_reverse(self):
        self.postbox.write_text("focus\n")
        dependency = '.package(path: "../SSignalKit")\n'
        self.managed_file.write_text(dependency)
        self.stage_sources()
        self.prepare()
        self.prepare("--reverse")
        self.assertEqual(self.postbox.read_text(), "focus\n")
        self.assertEqual(self.managed_file.read_text(), dependency)

    def test_conflict_leaves_every_file_untouched_in_either_direction(self):
        original = {
            self.postbox: "original\n",
            self.managed_file: self.legacy_dependency,
            self.account_manager: "private queue\n",
        }
        prepared = {
            self.postbox: "focus\n",
            self.managed_file: self.fixed_dependency,
            self.account_manager: "public queue accessor\n",
        }
        for arguments, sources in [((), original), (("--reverse",), prepared)]:
            for conflicting_path in sources:
                with self.subTest(arguments=arguments, conflict=conflicting_path):
                    for path, contents in sources.items():
                        path.write_text(contents)
                    conflicting_path.write_text("local\n")
                    before = {path: path.read_bytes() for path in sources}
                    result = self.run_script("prepare-telegram-ios.sh", *arguments)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertEqual({path: path.read_bytes() for path in sources}, before)


class Xcode27Tests(TemporaryTest):
    def setUp(self):
        super().setUp()
        self.copy_script("xcode27.sh")
        source = (ROOT / "scripts/xcode27.sh").read_text()
        project_paths = set(re.findall(r"^\s+(\S+\.xcodeproj/project\.pbxproj)$", source, re.MULTILINE))
        project_paths.add(str(MTPROTO_PROJECT))
        self.sources = []
        for name in sorted(project_paths):
            path = Path(name)
            if (ROOT / path).is_file():
                contents = (ROOT / path).read_text()
            else:
                contents = (
                    "\t\t1234567890ABCDEF12345678 /* Debug */ = {\n"
                    "\t\t\tisa = XCBuildConfiguration;\n"
                    "\t\t\tbuildSettings = {\n"
                    "\t\t\t\tMACOSX_DEPLOYMENT_TARGET = 10.13;\n"
                    "\t\t\t};\n\t\t};\n"
                )
            self.sources.append(write(self.root / path, contents))
        self.sources.append(write(
            self.root / "submodules/telegram-ios/submodules/TelegramCore/Package.swift",
            'let target = Target.target(name: "TelegramCore", swiftSettings: [.unsafeFlags(["-warnings-as-errors"])])\n',
        ))
        for name in [
            "packages/CallVideoLayer/Package.swift",
            "packages/DustLayer/Package.swift",
            "submodules/telegram-ios/submodules/MetalEngine/Package.swift",
        ]:
            self.sources.append(write(
                self.root / name,
                'let target = Target.target(name: "Shader", path: "Sources", resources: [.copy("Shader.metal")])\n',
            ))
        write(self.bin / "xcodebuild", '#!/bin/sh\necho "Status: installed"\n', executable=True)
        for command in [
            ["git", "init", "-q", str(self.root)],
            ["git", "-C", str(self.root), "add", "."],
            ["git", "-C", str(self.root), "-c", "user.name=Build Test", "-c", "user.email=build@example.invalid", "commit", "-qm", "fixture"],
        ]:
            subprocess.run(command, check=True, capture_output=True, text=True)

    def snapshot(self):
        return {path: path.read_bytes() for path in self.sources}

    def test_mtproto_apply_is_idempotent_and_revert_preserves_other_changes(self):
        before = self.snapshot()
        project = self.root / MTPROTO_PROJECT
        original = project.read_text()
        original_targets = re.findall(r"MACOSX_DEPLOYMENT_TARGET = ([^;]+);", original)
        self.assertTrue(original_targets)
        self.assertTrue(all(value == "10.13" for value in original_targets))

        result = self.run_script("xcode27.sh", "apply")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(
            re.findall(r"MACOSX_DEPLOYMENT_TARGET = ([^;]+);", project.read_text()),
            ["12.0"] * len(original_targets),
        )
        applied = self.snapshot()
        result = self.run_script("xcode27.sh", "apply")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.snapshot(), applied)

        self.assertIn("CURRENT_PROJECT_VERSION = 1;", project.read_text())
        project.write_text(project.read_text().replace("CURRENT_PROJECT_VERSION = 1;", "CURRENT_PROJECT_VERSION = 2;"))
        result = self.run_script("xcode27.sh", "revert")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        before[project] = original.replace("CURRENT_PROJECT_VERSION = 1;", "CURRENT_PROJECT_VERSION = 2;").encode()
        self.assertEqual(self.snapshot(), before)
        result = self.run_script("xcode27.sh", "revert")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.snapshot(), before)


if __name__ == "__main__":
    unittest.main()
