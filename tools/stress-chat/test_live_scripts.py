import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import check_avatar
import check_topic
import launcher


CASES = (
    (check_avatar.AvatarVideo, "test_static_header_avatar_opens_profile"),
    (check_avatar.AvatarVideo, "test_cached_portrait_reaches_chat_and_profile_offline"),
    (check_topic.ForumHistory, "test_spoiler_keeps_its_message_row_in_topic_history"),
)


class LiveScriptSessionTests(unittest.TestCase):
    def run_check(self, case, method, replacement=None):
        with tempfile.TemporaryDirectory() as folder:
            cache = Path(folder)
            state = cache / "running.json"
            own = "stress-aaaaaaaaaa"
            other = "stress-bbbbbbbbbb"
            commands = []

            def install(profile, pid):
                (cache / "sessions" / profile).mkdir(parents=True, exist_ok=True)
                state.write_text(json.dumps(dict(session=profile, pid=pid, marker=profile,
                                                 native=True, inspector=profile)))

            def start(args, rate, profile, rows=None):
                self.assertEqual(profile, own)
                install(profile, 111)
                if replacement == "before":
                    install(other, 222)
                return 111

            def inspector(command, **kwargs):
                env = kwargs["env"]
                commands.append((env.get("TGDEV_INFO"), env.get("TGDEV_EXPECT_PID")))
                if replacement == "during" and len(commands) == 1:
                    install(other, 222)
                reply = {"loom": [dict(screen="peer.info.page", elements=[
                    dict(id="title|title", text="Station 8"), dict(id="avatar.video"),
                    dict(id="peerHeader:avatar:video"), dict(id="history"),
                    dict(id="reaction-stars"), dict(text="secret"),
                ])]}
                return subprocess.CompletedProcess(command, 0, json.dumps(reply), "")

            check = case(method)
            with patch.multiple(launcher, CACHE=cache, STATE=state, FARM=None), \
                 patch.object(launcher, "_new_profile", return_value=own), \
                 patch.object(launcher, "_launch", side_effect=start), \
                 patch.object(launcher, "process_command", return_value=""), \
                 patch.object(launcher.os, "kill") as kill, \
                 patch.object(launcher.subprocess, "run", side_effect=inspector):
                try:
                    if replacement:
                        with self.assertRaisesRegex(ValueError, "stopped or replaced"):
                            getattr(check, method)()
                    else:
                        getattr(check, method)()
                finally:
                    check.doCleanups()
                kill.assert_not_called()
            self.assertIsNone(launcher._owner.get())
            if replacement:
                self.assertEqual(json.loads(state.read_text())["session"], other)
                self.assertTrue((cache / "sessions" / other).is_dir())
                self.assertEqual(commands, [] if replacement == "before" else [(own, "111")])
            else:
                self.assertFalse(state.exists())
                self.assertFalse((cache / "sessions" / own).exists())
                self.assertTrue(commands)
                self.assertTrue(all(command == (own, "111") for command in commands))

    def test_normal_checks_keep_their_session(self):
        for case, method in CASES:
            with self.subTest(method=method):
                self.run_check(case, method)

    def test_replacement_does_not_receive_commands_or_get_cleaned_up(self):
        for case, method in CASES:
            for replacement in ("before", "during"):
                with self.subTest(method=method, replacement=replacement):
                    self.run_check(case, method, replacement)


if __name__ == "__main__":
    unittest.main()
