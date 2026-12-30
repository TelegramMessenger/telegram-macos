import json
import multiprocessing
import os
import plistlib
import runpy
import signal
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch

import launcher


def run_cli(arguments, probing=None, resume=None):
    """Run the actual CLI with a Python stand-in for TelegramHost, without generating media."""
    cli = Path(launcher.__file__).with_name("stress-chat")
    host = """
from pathlib import Path
import sys, time
if "--night" in sys.argv:
    root = Path(sys.argv[sys.argv.index("--root") + 1])
    root.mkdir()
    (root / "stress-peer").write_text(sys.argv[sys.argv.index("--peer") + 1])
time.sleep(120)
"""
    popen = subprocess.Popen
    lookup = launcher.process_command

    def spawn(command, *args, **kwargs):
        if command[1:2] == ["--root"]:
            command = [command[0], "-c", host, *command[1:]]
        return popen(command, *args, **kwargs)

    def process_command(pid):
        if probing is not None and not probing.is_set():
            probing.set()
            if not resume.wait(40):
                raise RuntimeError("replacement never finished")
        return lookup(pid)

    with patch.object(launcher.fixtures, "prepare"), patch.object(subprocess, "Popen", spawn), \
         patch.object(launcher, "process_command", process_command), patch.object(sys, "argv", [str(cli), *arguments]):
        runpy.run_path(str(cli), run_name="__main__")


class LauncherTests(unittest.TestCase):
    def test_host_request_uses_a_distinct_sample_root_and_waits_for_the_peer(self):
        with tempfile.TemporaryDirectory() as folder:
            cache = Path(folder)
            app = cache / "Telegram"
            app.touch()
            args = SimpleNamespace(app=app, action="open", count=12, only=["photos"], without=[], hard=False, night=True, channel=True)
            def start(command, env, **kwargs):
                root = Path(command[command.index("--root") + 1])
                peer = command[command.index("--peer") + 1]
                self.assertEqual(root, cache / "sessions" / env["TG_ISOLATED_PROFILE"] / env["TG_ISOLATED_PROFILE"])
                self.assertEqual(peer, "8597704993")
                self.assertEqual(command[command.index("--sample") + 1], str(cache / "seed"))
                self.assertEqual(command[command.index("--open") + 1], "chat.screen")
                self.assertIn("--night", command)
                self.assertEqual(env["TG_OFFLINE_SEED_STRESS_RATE"], "10")
                root.mkdir()
                (root / "stress-peer").write_text(peer)
                return SimpleNamespace(pid=456)
            with patch.multiple(launcher, FARM=None, MAC=False, CACHE=cache, SEED=cache / "seed", STATE=cache / "running.json"), \
                 patch.object(launcher.fixtures, "prepare"), patch.object(launcher.subprocess, "Popen", side_effect=start):
                self.assertEqual(launcher.launch(args, 10), 456)

    def test_discovers_host_outside_farm(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(launcher, "FARM", None), patch.object(launcher, "MAC", False):
            root = Path(folder)
            for config in ("debug", "release"):
                product = root / "packages/TelegramHost/.build/target" / config / ("Telegram.exe" if os.name == "nt" else "Telegram")
                product.parent.mkdir(parents=True)
                with patch.object(launcher, "ROOT", root):
                    product.touch()
                    self.assertEqual(launcher.application(str(product)), product.resolve())
                    if config == "debug":
                        self.assertEqual(launcher.application(None), product)

    def test_discovers_windows_swiftbuild_for_host_architecture(self):
        for machine, arch in (("AMD64", "x86_64"), ("ARM64", "aarch64")):
            with self.subTest(machine=machine), tempfile.TemporaryDirectory() as folder, \
                 patch.multiple(launcher, ROOT=Path(folder), FARM=None, MAC=False, os=SimpleNamespace(name="nt")), \
                 patch("platform.machine", return_value=machine):
                products = Path(folder) / "packages/TelegramHost/.build/out/Products"
                other = "aarch64" if arch == "x86_64" else "x86_64"
                foreign = products / f"Debug-windows-{other}/Telegram.exe"
                foreign.parent.mkdir(parents=True)
                foreign.touch()
                with self.assertRaisesRegex(ValueError, "No app found"):
                    launcher.application(None)
                debug = products / f"Debug-windows-{arch}/Telegram.exe"
                release = products / f"Release-windows-{arch}/Telegram.exe"
                for app in (debug, release):
                    app.parent.mkdir()
                    app.touch()
                    self.assertEqual(launcher.application(None), app)
                    os.utime(app, (100, 100))
                self.assertEqual(launcher.application(str(debug)), debug.resolve())

    def test_missing_app(self):
        with self.assertRaisesRegex(ValueError, "App not found"):
            launcher.application("not-a-telegram-app-7132")

    def test_host_without_console_confirms_requested_chat(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            self.assertFalse(launcher.opened(root, 8597704992))
            (root / "stress-peer").write_text("8597704992")
            self.assertTrue(launcher.opened(root, 8597704992))
            self.assertFalse(launcher.opened(root, 8597704993))

    def test_macos_product_directory_and_binary(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(launcher, "FARM", None), patch.object(launcher, "MAC", True):
            root = Path(folder)
            app = root / "packages/TelegramHost/.build/arm64-apple-macosx/Products/Debug/Telegram gpui.app"
            binary = app / "Contents/MacOS/Telegram"
            binary.parent.mkdir(parents=True)
            binary.touch()
            with patch.object(launcher, "ROOT", root), patch("pathlib.Path.home", return_value=root):
                self.assertEqual(launcher.application(None), app)
                self.assertEqual(launcher.application(str(binary)), app.resolve())

    def test_live_sampling_uses_xcode_even_with_a_newer_host(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            debug = root / "Library/Developer/Xcode/DerivedData/Telegram-Test/Build/Products/Debug/Telegram.app"
            host = root / "packages/TelegramHost/.build/arm64-apple-macosx/Products/Release/Telegram gpui.app"
            for mtime, app in enumerate((debug, host), 1):
                binary = app / "Contents/MacOS/Telegram"
                binary.parent.mkdir(parents=True)
                binary.touch()
                (app / "Contents/Info.plist").write_bytes(plistlib.dumps({"SOURCE": "DEBUG"}))
                os.utime(app, (1700000000 + mtime, 1700000000 + mtime))
            with patch.multiple(launcher, ROOT=root, MAC=True, FARM=None), patch("pathlib.Path.home", return_value=root):
                self.assertEqual(launcher.application(None), host)
                for action in ("measure", "glitches"):
                    args = SimpleNamespace(action=action, app=None, count=300, only=[], without=[], hard=False)
                    with self.subTest(action=action), patch.object(launcher.fixtures, "history", side_effect=ValueError("reached fixtures")):
                        with self.assertRaisesRegex(ValueError, "reached fixtures"):
                            launcher.launch(args, 10)
                        args.app = str(host)
                        with self.assertRaisesRegex(ValueError, "Live sampling needs"):
                            launcher.launch(args, 10)

    def test_failed_spawn_removes_only_unpublished_profile(self):
        for managed in (False, True):
            with self.subTest(managed=managed), tempfile.TemporaryDirectory() as folder:
                cache = Path(folder)
                state = cache / "running.json"
                other = cache / "sessions" / "unrelated"
                other.mkdir(parents=True)
                evidence = other / "evidence"
                evidence.write_text("keep")
                args = SimpleNamespace(app=sys.executable, action="open", count=2, only=["text"],
                                       without=[], hard=False, night=False, channel=False)
                with patch.multiple(launcher, FARM=None, MAC=False, CACHE=cache, STATE=state, SEED=cache / "seed"), \
                     patch.object(launcher.fixtures, "prepare"), \
                     patch.object(subprocess, "Popen", side_effect=OSError("injected spawn failure")):
                    with self.assertRaisesRegex(OSError, "injected spawn failure"):
                        if managed:
                            with launcher.session(args, 0):
                                self.fail("failed session was yielded")
                        else:
                            launcher.launch(args, 0)
                self.assertFalse(state.exists())
                self.assertEqual(list((cache / "sessions").iterdir()), [other])
                self.assertEqual(evidence.read_text(), "keep")

    def test_native_copy_failure_removes_partial_profile_not_original(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            cache = root / "cache"
            app = root / "Telegram.app"
            binary = app / "Contents/MacOS/Telegram"
            binary.parent.mkdir(parents=True)
            binary.write_text("original")
            (app / "Contents/Info.plist").write_bytes(plistlib.dumps({"SOURCE": "DEBUG"}))
            state = cache / "running.json"
            args = SimpleNamespace(app=str(app), action="open", count=2, only=["text"],
                                   without=[], hard=False, night=False, channel=False)

            def partial_copy(source, destination):
                self.assertEqual(source, app)
                destination.mkdir()
                (destination / "partial-build").touch()
                raise OSError("injected copy failure")

            with patch.multiple(launcher, FARM=None, MAC=True, CACHE=cache, STATE=state, SEED=cache / "seed"), \
                 patch.object(launcher.fixtures, "prepare"), patch.object(launcher.shutil, "which", return_value="tool"), \
                 patch.dict(sys.modules, {"apps": SimpleNamespace(own_copy=partial_copy)}), \
                 patch.object(sys, "path", sys.path.copy()), patch.object(subprocess, "Popen") as spawn:
                with self.assertRaisesRegex(OSError, "injected copy failure"):
                    launcher.launch(args, 0)
                spawn.assert_not_called()
            self.assertFalse(state.exists())
            self.assertEqual(list((cache / "sessions").iterdir()), [])
            self.assertEqual(binary.read_text(), "original")

    def test_failed_profile_removal_reports_both_errors(self):
        with tempfile.TemporaryDirectory() as folder:
            cache = Path(folder)
            state = cache / "running.json"
            args = SimpleNamespace(app=sys.executable, action="open", count=2, only=["text"],
                                   without=[], hard=False, night=False, channel=False)
            with patch.multiple(launcher, FARM=None, MAC=False, CACHE=cache, STATE=state, SEED=cache / "seed"), \
                 patch.object(launcher.fixtures, "prepare"), \
                 patch.object(subprocess, "Popen", side_effect=OSError("spawn failure")), \
                 patch.object(launcher.shutil, "rmtree", side_effect=OSError("cleanup denied")):
                with self.assertRaisesRegex(OSError, "spawn failure.*could not remove unpublished profile.*cleanup denied"):
                    launcher.launch(args, 0)
            self.assertFalse(state.exists())
            self.assertEqual(len(list((cache / "sessions").iterdir())), 1)

    def test_failed_state_publication_stops_the_new_child(self):
        for failure, kind in (("write", OSError), ("replace", OSError),
                              ("write", KeyboardInterrupt), ("replace", KeyboardInterrupt)):
            for managed in (False, True):
                with self.subTest(failure=failure, kind=kind, managed=managed), tempfile.TemporaryDirectory() as folder:
                    cache = Path(folder)
                    state = cache / "running.json"
                    error = kind(f"injected state {failure} failure")
                    children = []
                    popen, write, replace = subprocess.Popen, Path.write_text, Path.replace
                    args = SimpleNamespace(app=sys.executable, action="open", count=2, only=["text"],
                                           without=[], hard=False, night=False, channel=False)

                    def spawn(command, *args, **kwargs):
                        child = popen([sys.executable, "-c", "import time; time.sleep(120)", *command[1:]],
                                      *args, **kwargs)
                        children.append(child)
                        return child

                    def write_state(path, *args, **kwargs):
                        if failure == "write" and path.name == "running.json":
                            raise error
                        return write(path, *args, **kwargs)

                    def replace_state(path, destination):
                        if failure == "replace" and Path(destination) == state:
                            raise error
                        return replace(path, destination)

                    with patch.multiple(launcher, FARM=None, MAC=False, CACHE=cache, STATE=state, SEED=cache / "seed"), \
                         patch.object(launcher.fixtures, "prepare"), patch.object(subprocess, "Popen", side_effect=spawn), \
                         patch.object(Path, "write_text", write_state), patch.object(Path, "replace", replace_state):
                        try:
                            with self.assertRaisesRegex(kind, f"injected state {failure} failure") as caught:
                                if managed:
                                    with launcher.session(args, 0):
                                        self.fail("failed session was yielded")
                                else:
                                    launcher.launch(args, 0)
                            self.assertIs(caught.exception, error)
                            self.assertEqual(len(children), 1)
                            self.assertIsNotNone(children[0].poll(), "unpublished child was left running")
                            self.assertFalse(state.exists())
                            self.assertEqual(list((cache / "sessions").iterdir()), [])
                        finally:
                            for child in children:
                                if child.poll() is None:
                                    child.kill()
                                child.wait(timeout=10)

    def test_cancelled_after_state_replace_stops_only_the_published_session(self):
        with tempfile.TemporaryDirectory() as folder:
            cache = Path(folder)
            state = cache / "running.json"
            args = SimpleNamespace(app=sys.executable, action="open", count=2, night=False, channel=False)
            child = Mock(pid=123)
            profile = "stress-1234567890"
            replace = Path.replace
            error = KeyboardInterrupt()

            def publish(path, destination):
                replace(path, destination)
                self.assertEqual(json.loads(state.read_text())["pid"], child.pid)
                raise error

            with patch.multiple(launcher, FARM=None, MAC=False, CACHE=cache, STATE=state, SEED=cache / "seed"), \
                 patch.object(launcher, "_new_profile", return_value=profile), patch.object(launcher.fixtures, "prepare"), \
                 patch.object(subprocess, "Popen", return_value=child), patch.object(Path, "replace", publish), \
                 patch.object(launcher, "process_command", side_effect=[profile, ""]), patch.object(os, "kill") as kill:
                with self.assertRaises(KeyboardInterrupt) as caught:
                    launcher.launch(args, 0, rows=[])
            self.assertIs(caught.exception, error)
            child.poll.assert_not_called()
            kill.assert_called_once_with(child.pid, signal.SIGTERM)
            self.assertFalse(state.exists())
            self.assertEqual(list((cache / "sessions").iterdir()), [])

    def test_unpublished_child_uses_its_handle_if_termination_times_out(self):
        for kill_fails in (False, True):
            with self.subTest(kill_fails=kill_fails), tempfile.TemporaryDirectory() as folder:
                cache = Path(folder)
                state = cache / "running.json"
                args = SimpleNamespace(app=sys.executable, action="open", count=2, only=["text"],
                                       without=[], hard=False, night=False, channel=False)
                child = Mock(pid=123)
                child.poll.return_value = None
                child.wait.side_effect = [subprocess.TimeoutExpired("child", 6), -9]
                if kill_fails:
                    child.kill.side_effect = OSError("cleanup denied")
                with patch.multiple(launcher, FARM=None, MAC=False, CACHE=cache, STATE=state, SEED=cache / "seed"), \
                     patch.object(launcher.fixtures, "prepare"), patch.object(subprocess, "Popen", return_value=child), \
                     patch.object(Path, "replace", side_effect=OSError("state replace failure")), \
                     patch.object(launcher.os, "kill") as raw_kill:
                    expected = "state replace failure.*cleanup denied" if kill_fails else "state replace failure"
                    with self.assertRaisesRegex(OSError, expected):
                        launcher.launch(args, 0)
                child.terminate.assert_called_once_with()
                child.kill.assert_called_once_with()
                self.assertEqual(child.wait.call_count, 1 if kill_fails else 2)
                raw_kill.assert_not_called()
                self.assertFalse(state.exists())
                self.assertEqual(len(list((cache / "sessions").iterdir())), int(kill_fails))

    def test_process_query_distinguishes_absence_from_failure(self):
        for system in ("nt", "posix"):
            with self.subTest(system=system), patch.object(launcher.os, "name", system):
                absent = subprocess.CompletedProcess([], 0 if system == "nt" else 1, "", "")
                with patch.object(launcher.subprocess, "run", return_value=absent):
                    self.assertEqual(launcher.process_command(123), "")
                with patch.object(launcher.subprocess, "run",
                                  return_value=subprocess.CompletedProcess([], 1, "", "lookup denied")):
                    with self.assertRaisesRegex(ValueError, "lookup denied"):
                        launcher.process_command(123)

    def test_failed_process_query_preserves_session_and_profile(self):
        for after_signal in (False, True):
            with self.subTest(after_signal=after_signal), tempfile.TemporaryDirectory() as folder:
                cache = Path(folder)
                state = cache / "running.json"
                session = "stress-0123456789"
                home = cache / "sessions" / session
                home.mkdir(parents=True)
                evidence = home / "stress-peer"
                evidence.write_text("test data")
                current = json.dumps(dict(pid=123, marker=session, session=session))
                state.write_text(current)
                failed = subprocess.CompletedProcess([], 1, "", "lookup denied")
                replies = [subprocess.CompletedProcess([], 0, session, ""), failed] if after_signal else [failed]
                with patch.multiple(launcher, FARM=None, CACHE=cache, STATE=state), \
                     patch.object(launcher.subprocess, "run", side_effect=replies), \
                     patch.object(os, "kill") as kill:
                    with self.assertRaisesRegex(ValueError, "lookup denied"):
                        launcher.stop()
                    self.assertEqual(kill.call_count, int(after_signal))
                    self.assertEqual(state.read_text(), current)
                    self.assertEqual(evidence.read_text(), "test data")
                with patch.multiple(launcher, FARM=None, CACHE=cache, STATE=state), \
                     patch.object(launcher, "process_command", return_value=""), \
                     patch.object(os, "kill") as kill:
                    self.assertTrue(launcher.stop())
                    kill.assert_not_called()
                    self.assertFalse(state.exists())
                    self.assertFalse(home.exists())

    def test_stale_pid_does_not_stop_another_process(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(launcher, "FARM", None), patch.object(launcher, "CACHE", Path(folder)):
            state = Path(folder) / "running.json"
            session = "stress-0123456789"
            state.write_text(json.dumps(dict(pid=123, marker=session, session=session)))
            with patch.object(launcher, "STATE", state), patch.object(launcher, "process_command", return_value="Telegram"), patch.object(os, "kill") as kill:
                launcher.stop()
                kill.assert_not_called()
                self.assertFalse(state.exists())

    def test_stop_kills_its_app_that_ignores_sigterm(self):
        for exits_after in (1, 2, None):
            with self.subTest(exits_after=exits_after), tempfile.TemporaryDirectory() as folder:
                state = Path(folder) / "running.json"
                session = "stress-0123456789"
                state.write_text(json.dumps(dict(pid=123, marker=session, session=session)))
                sent = []

                def kill(pid, sig):
                    sent.append(sig)
                    if exits_after is None:
                        raise ProcessLookupError

                with patch.multiple(launcher, FARM=None, CACHE=Path(folder), STATE=state), \
                     patch.object(launcher, "process_command", side_effect=lambda pid: "" if len(sent) == exits_after else session), \
                     patch.object(os, "kill", side_effect=kill), patch.object(launcher.time, "sleep"), patch("sys.stderr"):
                    launcher.stop()
                forced = getattr(signal, "SIGKILL", signal.SIGTERM)
                self.assertEqual(sent, [signal.SIGTERM, forced] if exits_after == 2 else [signal.SIGTERM])
                self.assertFalse(state.exists())

    def test_failed_readiness_check_stops_the_published_app(self):
        for failure, expected in ((KeyboardInterrupt(), KeyboardInterrupt), (OSError("cannot read stress-peer"), SystemExit)):
            with self.subTest(failure=type(failure).__name__), tempfile.TemporaryDirectory() as folder:
                cache = Path(folder)
                state = cache / "running.json"
                started = {}

                def fail(root, peer):
                    started.update(json.loads(state.read_text()))
                    self.assertIn(started["marker"], launcher.process_command(started["pid"]))
                    raise failure

                with patch.multiple(launcher, FARM=None, CACHE=cache, STATE=state, SEED=cache / "seed", opened=fail):
                    try:
                        with self.assertRaises(expected):
                            run_cli(["open", "--app", sys.executable, "--count", "12", "--rate", "0"])
                        self.assertNotIn(started["marker"], launcher.process_command(started["pid"]))
                        self.assertFalse(state.exists())
                        self.assertFalse((cache / "sessions" / started["session"]).exists())
                    finally:
                        launcher.stop()

    def test_pending_open_cannot_stop_its_replacement(self):
        ctx = multiprocessing.get_context("spawn")
        probing, resume = ctx.Event(), ctx.Event()
        with tempfile.TemporaryDirectory() as folder, \
             patch.dict(os.environ, STRESS_CHAT_CACHE=folder, FW_LANE="", LANE_DIR=""):
            state = Path(folder) / "running.json"
            args = ["open", "--app", sys.executable, "--count", "12", "--rate", "0"]
            first = ctx.Process(target=run_cli, args=([*args, "--only", "photos"], probing, resume))
            first.start()
            try:
                self.assertTrue(probing.wait(30), "the first open never reached its readiness check")
                original = json.loads(state.read_text())
                second = ctx.Process(target=run_cli, args=([*args, "--only", "stickers", "--night"],))
                second.start()
                try:
                    second.join(30)
                    self.assertEqual(second.exitcode, 0)
                finally:
                    if second.is_alive():
                        second.terminate()
                        second.join()
                replacement = json.loads(state.read_text())
                self.assertNotEqual(original["session"], replacement["session"])
                resume.set()
                first.join(30)
                self.assertEqual(first.exitcode, 1)
                self.assertTrue(state.exists(), "stale open removed the running replacement")
                self.assertEqual(json.loads(state.read_text()), replacement)
                self.assertIn(replacement["marker"], launcher.process_command(replacement["pid"]))
            finally:
                resume.set()
                if first.is_alive():
                    first.terminate()
                    first.join()
                cli = Path(launcher.__file__).with_name("stress-chat")
                subprocess.run([sys.executable, "-B", str(cli), "stop"], check=True, timeout=30)
            self.assertFalse(state.exists())
            self.assertNotIn(replacement["marker"], launcher.process_command(replacement["pid"]))

    def test_managed_commands_cannot_follow_a_replacement(self):
        with tempfile.TemporaryDirectory() as folder:
            state = Path(folder) / "running.json"
            replacement = dict(session="stress-1234567890", pid=42, native=False)
            with patch.multiple(launcher, CACHE=Path(folder), STATE=state), patch.object(launcher, "_launch", return_value=42):
                with self.assertRaisesRegex(ValueError, "stopped or replaced"):
                    with launcher.session(None, 10):
                        state.write_text(json.dumps(replacement))
                        launcher.dev("fling")
                self.assertEqual(json.loads(state.read_text()), replacement)
                with self.assertRaisesRegex(ValueError, "Mac Xcode Debug"):
                    launcher.dev("fling")

    def test_mac_check_cannot_drive_or_stop_a_replacement(self):
        import live
        with tempfile.TemporaryDirectory() as folder:
            cache = Path(folder)
            state = cache / "running.json"
            replacement = dict(session="stress-1234567890", pid=43, native=True, marker="stress-1234567890",
                               inspector=str(cache / "replacement.json"))
            home = cache / "sessions" / replacement["session"]
            home.mkdir(parents=True)

            def opened(args, rate, profile, rows=None):
                state.write_text(json.dumps(dict(session=profile, pid=42, native=True, marker=profile,
                                                 inspector=str(cache / "old.json"))))
                return 42

            with patch.multiple(launcher, CACHE=cache, STATE=state, FARM=None, _launch=opened), \
                 patch.object(launcher.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, "{}", "")) as inspect, \
                 patch.object(launcher.os, "kill") as kill:
                d = live.Mac(None, cache)
                d.start(0, [])
                old = json.loads(state.read_text())
                self.assertEqual(d.home, cache / "sessions" / old["session"])
                d.tree()
                self.assertEqual(inspect.call_args.kwargs["env"]["TGDEV_INFO"], str(cache / "old.json"))
                inspect.reset_mock()
                state.write_text(json.dumps(replacement))
                try:
                    with self.assertRaisesRegex(ValueError, "stopped or replaced"):
                        d.tree()
                    inspect.assert_not_called()
                finally:
                    d.stop()
                self.assertEqual(json.loads(state.read_text()), replacement)
                self.assertTrue(home.is_dir())
                kill.assert_not_called()
                self.assertIsNone(launcher._owner.get())

    def test_mac_check_uses_its_owner_for_commands_and_cleanup(self):
        import live
        with tempfile.TemporaryDirectory() as folder:
            cache = Path(folder)
            state = cache / "running.json"
            def opened(args, rate, profile, rows=None):
                state.write_text(json.dumps(dict(session=profile, pid=42, native=True, marker=profile,
                                                 inspector=str(cache / "old.json"))))
                (cache / "sessions" / profile).mkdir(parents=True)
                return 42

            with patch.multiple(launcher, CACHE=cache, STATE=state, FARM=None, _launch=opened), \
                 patch.object(launcher.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, "{}", "")) as inspect, \
                 patch.object(launcher, "process_command", return_value=""):
                d = live.Mac(None, cache)
                d.start(0, [])
                try:
                    d.tree()
                    self.assertEqual(inspect.call_args.kwargs["env"]["TGDEV_EXPECT_PID"], "42")
                    home = d.home
                    self.assertTrue(home.is_dir())
                finally:
                    d.stop()
                self.assertFalse(state.exists())
                self.assertFalse(home.exists())
                self.assertIsNone(launcher._owner.get())

    def test_mac_check_replaced_while_opening_keeps_its_own_home(self):
        import live
        with tempfile.TemporaryDirectory() as folder:
            cache = Path(folder)
            state = cache / "running.json"
            replacement = dict(session="stress-1234567890", pid=43, native=True, marker="stress-1234567890",
                               inspector=str(cache / "replacement.json"))
            def opened(args, rate, profile, rows=None):
                state.write_text(json.dumps(replacement))
                return 42

            with patch.multiple(launcher, CACHE=cache, STATE=state, FARM=None, _launch=opened), \
                 patch.object(launcher.os, "kill") as kill:
                d = live.Mac(None, cache)
                try:
                    with self.assertRaisesRegex(ValueError, "stopped or replaced"):
                        d.start(0, [])
                finally:
                    d.stop()
                self.assertEqual(json.loads(state.read_text()), replacement)
                kill.assert_not_called()
                self.assertIsNone(launcher._owner.get())

    def test_inspector_replaced_after_reading_the_session(self):
        with tempfile.TemporaryDirectory() as folder:
            cache = Path(folder)
            state, inspector = cache / "running.json", cache / "inspector.json"
            inspector.write_text(json.dumps(dict(pid=43, socket=str(cache / "unused"), token="test")))

            def opened(args, rate, profile, rows=None):
                state.write_text(json.dumps(dict(session=profile, pid=42, native=True, inspector=str(inspector))))
                return 42

            with patch.multiple(launcher, CACHE=cache, STATE=state, FARM=None, _launch=opened):
                with launcher.session(None, 10):
                    try:
                        with self.assertRaisesRegex(ValueError, "inspector process changed"):
                            launcher.dev("fling")
                    finally:
                        state.unlink()

    def test_live_commands_leave_current_session_when_their_launch_fails(self):
        import check_history
        import glitches
        import measure

        args = SimpleNamespace(action="open", app=None, count=12, only=[], without=[], hard=False, night=False, channel=False,
                               compare=None, output=None, rate=0, replay=None)
        with tempfile.TemporaryDirectory() as folder:
            cache = Path(folder)
            state = cache / "running.json"
            session = "stress-0123456789"
            current = json.dumps(dict(pid=123, marker=session, session=session))
            with patch.multiple(launcher, FARM=None, MAC=True, CACHE=cache, STATE=state), \
                 patch.object(launcher, "application", return_value=cache / "missing.app"), \
                 patch.object(launcher.shutil, "which", return_value="ffmpeg"), \
                 patch.object(launcher, "process_command", return_value="") as identify:
                for command, argument in ((measure.measure, args), (glitches.run, args), (check_history.traverse, "10")):
                    with self.subTest(command=command.__name__):
                        state.write_text(current)
                        with self.assertRaisesRegex(ValueError, "Expected the Telegram executable"):
                            command(argument)
                        self.assertTrue(state.exists())
                        self.assertEqual(state.read_text(), current)
                        identify.assert_not_called()
