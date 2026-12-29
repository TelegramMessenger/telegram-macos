import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock
from pathlib import Path

sys.dont_write_bytecode = True
ROOT = Path(tempfile.mkdtemp(prefix="fw-test-", dir=None if os.environ.get("FW_SANDBOX") else "/private/tmp")).resolve()
os.environ.update(FW_HOME=str(ROOT), FW_HOST="none", GIT_CONFIG_GLOBAL="/dev/null", GIT_AUTHOR_NAME="a", GIT_AUTHOR_EMAIL="a@b", GIT_COMMITTER_NAME="a",
                  GIT_COMMITTER_EMAIL="a@b", GIT_ALLOW_PROTOCOL="file")
os.environ.pop("FW_SLOT", None)
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from fwlib import agent, host, main, pins, slots  # noqa: E402

host.CONFIG.update(slots=2, slot_gb=1, free_gb=0, builds=1)


def git(repo, *arguments):
    return subprocess.run(["git", "-C", str(repo), *arguments], check=True, capture_output=True, text=True).stdout.strip()


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def repository(path, files):
    path.mkdir(parents=True)
    git(path, "init", "-q", "-b", "beta")
    for name, text in files.items():
        write(path / name, text)
    git(path, "add", "-A")
    git(path, "commit", "-q", "-m", "first")
    return git(path, "rev-parse", "HEAD")


def make_set(name, library, api, sha):
    folder = host.PINS / "sets" / name
    source = folder / "telegram-ios"
    subprocess.run(["git", "clone", "-q", str(ROOT / "ios"), str(source)], check=True)
    git(source, "checkout", "-q", "--detach", sha)
    write(source / "generated.swift", api)
    write(folder / "builds/core-xprojects/opus/build/lib.a", library)
    write(folder / "builds/core-xprojects/wallet-engine/build/WalletEngineFFI.swift", "ffi")
    write(folder / "builds/LINKS.txt", "core-xprojects/opus/build\n")
    write(folder / "dot-build/api/state.json", "{}")
    inputs = git(host.MAIN, "rev-parse", "HEAD:core-xprojects/opus")
    write(folder / "SET.txt", f"native submodules/telegram-ios {sha} sets/{name}/telegram-ios\ninput core-xprojects/opus {inputs}\n")
    return folder


class Farm(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.ios = repository(ROOT / "ios", {"Core.swift": "core"})
        repository(host.MAIN, {"README.md": "read me", "core-xprojects/opus/build.sh": "make", ".gitignore": "build/\n.build/\nresults/\n*.swiftgen\n" + pins.WALLET + "\n",
                               "packages/ChatUI/Package.swift": "package"})
        git(host.MAIN, "update-index", "--add", "--cacheinfo", f"160000,{cls.ios},submodules/telegram-ios")
        git(host.MAIN, "commit", "-q", "-m", "gitlink")
        origin = ROOT / "origin.git"
        subprocess.run(["git", "clone", "-q", "--bare", str(host.MAIN), str(origin)], check=True)
        git(host.MAIN, "remote", "add", "origin", str(origin))
        git(host.MAIN, "fetch", "-q", "origin")
        make_set("1", "library one", "api one", cls.ios)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(ROOT)

    def tearDown(self):
        for slot in slots.slots():
            if slot.lease:
                slots.end(slot)

    def saved(self, lane):
        return sorted(str(p.relative_to(sorted((host.HANDOVER / lane).iterdir())[-1])) for p in host.HANDOVER.glob(f"{lane}/*/**/*") if p.is_file())

    def test_start_makes_a_complete_tree(self):
        slot = slots.start("first", pid=os.getpid())
        self.assertEqual((slot.tree / "core-xprojects/opus/build/lib.a").read_text(), "library one")
        self.assertEqual((slot.tree / "submodules/telegram-ios/generated.swift").read_text(), "api one")
        self.assertFalse((slot.tree / "submodules/telegram-ios").is_symlink())
        self.assertEqual(os.readlink(slot.tree / "packages/ChatUI/.build"), str(slot.spm / "ChatUI"))
        self.assertEqual(git(slot.tree, "rev-parse", "HEAD"), git(host.MAIN, "rev-parse", "HEAD"))

    def test_an_untouched_slot_saves_nothing_and_keeps_its_builds(self):
        slot = slots.start("quiet", pid=os.getpid())
        write(slot.dd / "Build/object.o", "object")
        write(slot.out / "Telegram.app/x", "copy")
        times = (slot.tree / "README.md").stat().st_mtime_ns
        (host.HANDOVER / "quiet").mkdir(parents=True)
        slots.end(slot)
        self.assertFalse((host.HANDOVER / "quiet").exists())
        self.assertFalse((host.HANDOVER / "quiet").exists())
        self.assertTrue((slot.dd / "Build/object.o").exists())
        self.assertEqual(list(slot.out.iterdir()), [])
        slots.start("next", pid=os.getpid())
        self.assertEqual((slot.tree / "README.md").stat().st_mtime_ns, times)

    def test_the_end_saves_work_and_removes_litter(self):
        slot = slots.start("messy", pid=os.getpid())
        write(slot.tree / "README.md", "committed")
        git(slot.tree, "commit", "-q", "-am", "work")
        write(slot.tree / "README.md", "edited")
        write(slot.tree / "note.md", "note")
        write(slot.tree / "tools/results/shot.png", "ignored litter")
        write(slot.tree / "core-xprojects/opus/build/lib.a", "broken")
        write(slot.tree / "submodules/telegram-ios/Core.swift", "changed core")
        slots.end(slot)
        self.assertEqual(self.saved("messy"), ["telegram-ios/Core.swift", "telegram.bundle", "telegram.patch", "telegram/note.md"])
        self.assertEqual((slot.tree / "README.md").read_text(), "read me")
        self.assertFalse((slot.tree / "note.md").exists() or (slot.tree / "tools").exists())
        self.assertEqual((slot.tree / "core-xprojects/opus/build/lib.a").read_text(), "library one")
        self.assertEqual((slot.tree / "submodules/telegram-ios/Core.swift").read_text(), "core")

    def test_end_saves_uncommitted_deletions_in_pinned_checkout(self):
        slot = slots.start("deleted-pin", pid=os.getpid())
        source = slot.tree / "submodules/telegram-ios/Core.swift"
        source.unlink()
        slots.end(slot)
        self.assertEqual(self.saved("deleted-pin"), ["telegram-ios.deleted.json"])
        manifest = next((host.HANDOVER / "deleted-pin").glob("*/telegram-ios.deleted.json"))
        self.assertEqual(json.loads(manifest.read_text()), ["Core.swift"])
        self.assertEqual(source.read_text(), "core")

    def test_a_dead_owner_frees_its_slot_and_its_programs_stop(self):
        ended = subprocess.Popen(["sleep", "60"])
        slot = slots.start("dead", pid=ended.pid)
        write(slot.tree / "note.md", "note")
        left = subprocess.Popen(["sleep", "60"], cwd=slot.tree, start_new_session=True)
        ended.kill()
        ended.wait()
        slots.reap()
        self.assertIsNone(slot.lease)
        self.assertIsNotNone(left.wait(5))
        self.assertEqual(self.saved("dead"), ["telegram/note.md"])

    def test_a_late_cleaner_never_ends_the_next_lane(self):
        slot = slots.start("before", pid=os.getpid())
        old = slot.lease
        slots.end(slot)
        slot = slots.start("after", pid=os.getpid())
        slots.end(slot, old)
        self.assertEqual(slot.lease["lane"], "after")

    def test_a_live_owner_is_alive_in_every_language_and_time_zone(self):
        slots.start("abroad", pid=os.getpid())
        script = "import sys;sys.path.insert(0,sys.argv[1])\nfrom fwlib import slots\nprint([s.alive() for s in slots.slots() if s.lease])"
        for language, zone in (("C", "UTC"), ("de_DE.UTF-8", "Asia/Dubai"), ("ja_JP.UTF-8", "America/New_York")):
            environment = {"FW_HOME": str(ROOT), "FW_HOST": "none", "PATH": "/usr/bin:/bin", "LC_ALL": language, "TZ": zone}
            answer = subprocess.run([sys.executable, "-B", "-c", script, str(host.TOOL)], env=environment, capture_output=True, text=True)
            self.assertEqual(answer.stdout, "[True]\n", answer.stderr)

    def test_two_lanes_never_share_a_slot(self):
        first, second = slots.start("one", pid=os.getpid()), slots.start("two", pid=os.getpid())
        self.assertNotEqual(first.number, second.number)
        with self.assertRaises(host.Failure):
            slots.start("three", pid=os.getpid())
        self.assertEqual(slots.start("one", pid=os.getpid()).number, first.number)

    def test_a_lane_in_a_sandbox_waits_for_the_set_that_reap_builds(self):
        have, builder = host.PINS / "sets/1", host.PINS / "refresh-pins.sh"
        away = ROOT / "away"
        have.rename(away)
        write(builder, f'#!/bin/bash\necho "$1 $DEVELOPER_DIR" >> {ROOT}/asked\nmv {away} {have}\n')
        builder.chmod(0o755)
        commit = git(host.MAIN, "rev-parse", "HEAD")
        with mock.patch.dict(os.environ, FW_SANDBOX="1"), mock.patch.object(pins.time, "sleep") as sleep:
            sleep.side_effect = lambda _: self.assertFalse((ROOT / "asked").exists())
            self.assertRaises(host.Failure, pins.sources, host.MAIN, commit)
            with mock.patch.dict(os.environ):
                os.environ.pop("FW_SANDBOX")
                os.environ.pop("DEVELOPER_DIR", None)
                main.reap([])
            self.assertIn("submodules/telegram-ios", pins.sources(host.MAIN, commit))
        self.assertEqual((ROOT / "asked").read_text(), f"origin/beta {host.XCODE}\n")
        builder.unlink()

    def test_mac_library_inputs(self):
        script = Path(__file__).resolve().parents[3] / "scripts/framework-inputs.sh"
        with tempfile.TemporaryDirectory(dir=ROOT) as temp:
            repo = Path(temp) / "repo"
            path = "core-xprojects/ffmpeg"
            project = repo / path
            repository(repo, {f"{path}/build.sh": "make", f"{path}/ffmpeg_windows.py": "win", ".gitignore": "build/\n"})
            original = git(repo, "rev-parse", f"HEAD:{path}")
            folder = Path(temp) / "sets/old"
            write(folder / "SET.txt", f"input {path} {original}\n")

            def fits():
                with mock.patch.object(pins, "PINS", Path(temp)):
                    return pins.fitting_set(repo, "HEAD", {})[0]

            def fingerprint():
                return subprocess.check_output(["bash", "-ec", '. "$1"; framework_path_fingerprint "$2"', "test", script, project], text=True).strip()

            before = fingerprint()
            self.assertEqual(fits(), folder)
            write(project / "ffmpeg_windows.py", "changed")
            write(project / "test_ffmpeg.py", "new test")
            self.assertEqual(fingerprint(), before)
            git(repo, "add", ".")
            git(repo, "commit", "-qm", "windows and tests")
            self.assertEqual(fits(), folder)
            self.assertEqual(fingerprint(), before)
            old = original + ".e3b0c44298fc"
            write(project / "build/.framework-stamp", f"input:{path}={old}\n")
            self.assertEqual(fingerprint(), old)
            write(project / "build.sh", "make again")
            self.assertNotEqual(fingerprint(), old)
            git(repo, "commit", "-qam", "mac build changes")
            self.assertIsNone(fits())
            self.assertNotEqual(fingerprint(), old)

    def test_call_builders_and_patch(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as temp:
            repo = Path(temp) / "repo"
            path = "core-xprojects/calls"
            repository(repo, {f"{path}/tde2e.patch": "mac"})
            original = git(repo, "rev-parse", f"HEAD:{path}")
            for name in ["opus.py", "calls.py", "calls_windows.py", "test_calls.py", "windows.cmake", "linux.cmake"]:
                write(repo / path / name, "portable")
            git(repo, "add", ".")
            git(repo, "commit", "-qm", "portable scripts")
            self.assertTrue(pins.same_inputs(repo, path, original, git(repo, "rev-parse", f"HEAD:{path}")))
            write(repo / path / "tde2e.patch", "changed")
            git(repo, "commit", "-qam", "change mac patch")
            self.assertFalse(pins.same_inputs(repo, path, original, git(repo, "rev-parse", f"HEAD:{path}")))

    def test_project_without_exclusions_keeps_its_stamp(self):
        script = Path(__file__).resolve().parents[3] / "scripts/framework-inputs.sh"
        with tempfile.TemporaryDirectory(dir=ROOT) as temp:
            repo = Path(temp) / "repo"
            path = "core-xprojects/tde2e"
            repository(repo, {f"{path}/tde2e.sh": "make", f"{path}/vendor/test_sample.py": "nested"})
            command = ["bash", "-ec", '. "$1"; framework_path_fingerprint "$2"', "test", script, repo / path]
            expected = git(repo, "rev-parse", f"HEAD:{path}") + ".e3b0c44298fc"
            self.assertEqual(subprocess.check_output(command, text=True).strip(), expected)
            write(repo / path / "vendor/test_sample.py", "real input")
            self.assertNotEqual(subprocess.check_output(command, text=True).strip(), expected)

    def test_a_new_set_replaces_only_what_differs(self):
        source, target = ROOT / "mirror/a", ROOT / "mirror/b"
        write(source / "same", "same")
        write(source / "moved/file", "old")
        state, _ = pins.mirror(source, target, None)
        times = (target / "same").stat().st_mtime_ns
        other = ROOT / "mirror/c"
        write(other / "same", "same")
        write(other / "moved", "now a file")
        state, count = pins.mirror(other, target, state)
        self.assertEqual((target / "same").stat().st_mtime_ns, times)
        self.assertEqual((target / "moved").read_text(), "now a file")
        self.assertEqual(pins.mirror(other, target, state)[1], 0)

    def test_the_limit_removes_the_oldest_package_build_first(self):
        slot = slots.Slot(9)
        for name, age in (("Old", 900), ("New", 10)):
            write(slot.spm / name / "x", "x")
            os.utime(slot.spm / name, (time.time() - age, time.time() - age))
        write(slot.dd / "Build/x", "x")
        sizes = {"dd": 0.5, "spm": 0.8, "Old": 0.4, "New": 0.4}
        original, slots.size_gb = slots.size_gb, lambda folder: sizes.get(folder.name, 0)
        try:
            slots.trim(slot)
        finally:
            slots.size_gb = original
        self.assertFalse((slot.spm / "Old/x").exists())
        self.assertTrue((slot.spm / "New/x").exists() and (slot.dd / "Build/x").exists())

    def test_the_shared_caches_have_a_limit_and_a_running_build_keeps_them(self):
        cache = slots.SHARED[0]
        for name, age in (("old", 900), ("new", 10)):
            write(cache / name / "x", "x" * 40_000)
            os.utime(cache / name, (time.time() - age,) * 2)
        before, builders = host.CONFIG["shared_gb"], slots.BUILDERS
        host.CONFIG["shared_gb"] = host.size_gb(cache / "new") * 1.5
        try:
            slots.BUILDERS = {"python3", "Python", Path(sys.executable).name}
            slots.trim_shared()
            self.assertTrue((cache / "old").exists())
            slots.BUILDERS = set()
            slots.trim_shared()
        finally:
            host.CONFIG["shared_gb"], slots.BUILDERS = before, builders
        self.assertEqual([p.name for p in cache.iterdir()], ["new"])

    def test_the_end_removes_derived_data_outside_the_slot(self):
        slot = slots.start("stray", pid=os.getpid())
        for name, path in (("Mine-abc", slot.tree / "Telegram-Mac.xcworkspace"), ("Other-abc", "/elsewhere/Telegram-Mac.xcworkspace")):
            write(slots.DERIVED / name / "info.plist", "")
            (slots.DERIVED / name / "info.plist").write_bytes(plistlib.dumps({"WorkspacePath": str(path)}))
        slots.end(slot)
        self.assertEqual([p.name for p in slots.DERIVED.glob("*-abc")], ["Other-abc"])

    def test_a_full_disk_costs_the_idle_slots_their_builds_first_and_then_refuses(self):
        for slot in slots.slots():
            write(slot.dd / "Build/x", "x")
        original, slots.free_gb = slots.free_gb, lambda: -1
        try:
            with self.assertRaises(host.Failure):
                slots.start("full", pid=os.getpid())
        finally:
            slots.free_gb = original
        self.assertEqual(sum((slot.dd / "Build/x").exists() for slot in slots.slots()), 1)

    def test_a_place_is_free_again_when_its_holder_is_killed(self):
        script = "import sys,time;sys.path.insert(0,sys.argv[1])\nfrom fwlib import host\nwith host.turn('build',1): print('in',flush=True); time.sleep(60)"
        holder = subprocess.Popen([sys.executable, "-B", "-c", script, str(host.TOOL)], stdout=subprocess.PIPE, text=True)
        self.assertEqual(holder.stdout.readline(), "in\n")
        self.assertEqual(host.busy("build", 1), 1)
        holder.kill()
        holder.wait()
        holder.stdout.close()
        with host.turn("build", 1):
            self.assertEqual(host.busy("build", 1), 1)
        self.assertEqual(host.busy("build", 1), 0)

    def test_an_overloaded_machine_delays_a_build_only_for_a_while(self):
        original, os.getloadavg = os.getloadavg, lambda: (10_000, 0, 0)
        began = time.time()
        try:
            host.calm(minutes=0.02)
        finally:
            os.getloadavg = original
        self.assertLess(time.time() - began, 10)

    @unittest.skipIf(os.environ.get("FW_SANDBOX"), "no sandbox inside a sandbox")
    def test_a_question_for_help_never_pushes(self):
        with mock.patch.object(main.slots, "current", side_effect=AssertionError("it ran")), mock.patch("builtins.print") as shown:
            for command in main.COMMANDS:
                main.main([command, "--help"])
            self.assertEqual(shown.call_count, len(main.COMMANDS))
            with self.assertRaises(SystemExit) as refused:
                main.main(["push", "beta"])
        self.assertEqual(refused.exception.code, 1)

    def test_the_sandbox_allows_only_the_lanes_own_folders(self):
        slot = slots.start("boxed", pid=os.getpid())
        outside = ROOT / "projects/litter"
        code = subprocess.run(agent.wrap(slot, "boxed", ["/bin/sh", "-c", f"echo 1 > {slot.out}/fine; echo 1 > {outside}"]), capture_output=True)
        self.assertTrue((slot.out / "fine").exists())
        self.assertNotEqual(code.returncode, 0)
        self.assertFalse(outside.exists())

    def test_test_rejects_extra_arguments(self):
        with mock.patch.object(main.slots, "current"), mock.patch.object(main.build, "test") as run_test:
            with self.assertRaises(host.Failure):
                main.test(["P", "C", "testX"])
            run_test.assert_not_called()

    def test_unknown_class_in_multiple_targets_fails(self):
        from fwlib import build
        with tempfile.TemporaryDirectory(dir=ROOT) as temp:
            pkg = Path(temp)
            write(pkg / "Tests/A/T.swift", "class C {}")
            write(pkg / "Tests/B/T.swift", "class D {}")
            slot = mock.Mock(tree=pkg)
            with mock.patch.object(build, "package_folder", return_value=pkg), mock.patch.object(build, "xctest") as xctest:
                with self.assertRaises(host.Failure):
                    build.test(slot, "P", "Missing/testX")
                xctest.assert_not_called()

    def test_scheme_escapes_xml_attribute_values(self):
        import xml.etree.ElementTree as ET
        from fwlib import build
        parsed = ET.fromstring(build.scheme_text("A&B", 'T"1'))
        ref = parsed.find(".//BuildableReference")
        self.assertEqual(ref.attrib["ReferencedContainer"], "container:packages/A&B")
        self.assertEqual(ref.attrib["BlueprintName"], 'T"1')


class PinnedHandover(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name)
        self.source, self.work, self.target = (root / name for name in ("source", "work", "handover"))
        repository(self.source, {"Removed.swift": "remove", "Kept.swift": "keep",
                                 "nested/line\nbreak.swift": "nested", "replace": "file"})
        (self.source / "link").symlink_to("Kept.swift")
        git(self.source, "add", "link")
        git(self.source, "commit", "-qm", "link")
        shutil.copytree(self.source, self.work, symlinks=True)
        self.known = [str(self.source), pins.walk(self.work)]

    def save(self):
        return slots.save_pinned(self.work, self.target, "telegram-ios", self.known)

    def test_unchanged_clone_has_no_handover(self):
        self.assertEqual(self.save(), [])
        self.assertFalse(self.target.exists())

    def test_executable_change_is_saved_and_repaired(self):
        script = self.work / "Kept.swift"
        script.chmod(0o755)
        self.assertEqual(self.save(), ["telegram-ios/"])
        self.assertEqual((self.target / "telegram-ios/Kept.swift").stat().st_mode & 0o111, 0o111)
        state, count = pins.mirror(self.source, self.work, self.known)
        self.assertEqual(count, 1)
        self.assertEqual(script.stat().st_mode & 0o111, 0)
        self.assertEqual(pins.mirror(self.source, self.work, state)[1], 0)

    def test_a_link_to_the_pin_is_never_an_unchanged_clone(self):
        source, target = self.source / "Kept.swift", self.work / "tool"
        target.symlink_to(source)
        _, count = pins.mirror(source, target, [str(source), pins.walk(source)])
        self.assertEqual(count, 1)
        self.assertFalse(target.is_symlink())
        self.assertNotEqual(target.stat().st_ino, source.stat().st_ino)

    def test_legacy_record_uses_the_pin_for_executable_bits_only(self):
        (self.source / "Kept.swift").chmod(0o755)
        script = self.work / "Kept.swift"
        script.chmod(0o755)
        os.utime(script, (100, 100))
        record = {rel: list(row) for rel, row in pins.walk(self.work).items()}
        self.known[1] = {rel: row[:3] for rel, row in record.items()}
        self.assertEqual(self.save(), [])
        tree = self.work.parent
        (tree / ".git").mkdir()
        self.assertEqual(pins.bring(tree, {"work": self.source}, {"work": self.known}), {})
        self.assertEqual(pins.book(tree), {"work": [str(self.source), record]})
        script.chmod(0o644)
        self.assertEqual(self.save(), ["telegram-ios/"])
        self.assertEqual(list((self.target / "telegram-ios").iterdir()), [self.target / "telegram-ios/Kept.swift"])

    def test_switching_a_single_file_pin_updates_its_mode_and_book(self):
        source, other = self.source / "Kept.swift", self.source / "other"
        shutil.copy2(source, other)
        other.chmod(0o755)
        os.utime(other, (100, 100))
        pins.bring(self.work, {"tool": source}, {})
        tool = self.work / "tool"
        when = tool.stat().st_mtime_ns
        self.assertEqual(pins.bring(self.work, {"tool": other}, pins.book(self.work)), {"tool": 1})
        self.assertEqual(tool.stat().st_mode & 0o111, 0o111)
        self.assertEqual(tool.stat().st_mtime_ns, when)
        self.assertEqual(pins.book(self.work)["tool"][0], str(other))
        self.assertEqual(pins.bring(self.work, {"tool": other}, pins.book(self.work)), {})

    def test_deleted_source_alone_creates_a_handover(self):
        (self.work / "Removed.swift").unlink()
        self.assertEqual(self.save(), ["telegram-ios.deleted.json"])
        self.assertEqual(json.loads((self.target / "telegram-ios.deleted.json").read_text()), ["Removed.swift"])
        self.assertEqual(git(self.work, "status", "--short"), "D Removed.swift")

    def test_deletions_alongside_edits_preserve_exact_paths(self):
        (self.work / "Removed.swift").unlink()
        (self.work / "link").unlink()
        shutil.rmtree(self.work / "nested")
        (self.work / "replace").unlink()
        write(self.work / "replace/child.swift", "new child")
        write(self.work / "Kept.swift", "edited contents")
        write(self.work / "Added.swift", "new file")
        self.assertEqual(self.save(), ["telegram-ios/", "telegram-ios.deleted.json"])
        self.assertEqual(json.loads((self.target / "telegram-ios.deleted.json").read_text()),
                         ["Removed.swift", "link", "nested/line\nbreak.swift", "replace"])
        files = self.target / "telegram-ios"
        self.assertEqual((files / "Added.swift").read_text(), "new file")
        self.assertEqual((files / "Kept.swift").read_text(), "edited contents")
        self.assertEqual((files / "replace/child.swift").read_text(), "new child")

    def test_edit_without_deletion_keeps_the_existing_handover_format(self):
        write(self.work / "Kept.swift", "edited contents")
        self.assertEqual(self.save(), ["telegram-ios/"])
        self.assertEqual((self.target / "telegram-ios/Kept.swift").read_text(), "edited contents")
        self.assertFalse((self.target / "telegram-ios.deleted.json").exists())


if __name__ == "__main__":
    unittest.main()
