import runpy
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

import drive_live


api = SimpleNamespace(**runpy.run_path(str(drive_live.root / "packages/Loom/tools/drive/drive.py")))


class LiveTests(unittest.TestCase):
    def test_isolation(self):
        env = {"TG_ISOLATED_PROFILE": "my-lab"}
        drive_live.check_profile(env)
        for values in ({}, dict(env, TGDEV_PROFILE="other"), dict(env, TGDEV_INFO="other"),
                       dict(env, TG_ISOLATED_PROFILE="../other")):
            with self.assertRaises(ValueError):
                drive_live.check_profile(values)

    def test_protected_and_unapproved(self):
        send = Mock()
        for screen, route in [("wallet.sendComment", "settings"), ("settings.password", "settings"),
                              ("settings.privacy", "settings/privacy/passcode"), ("settings.auth.code", "chat:42"),
                              ("settings", "tg://settings"), ("settings", "settings/devices/terminate-sessions")]:
            with self.assertRaises(ValueError):
                drive_live.inspect(screen, route, send, Mock(), api)
        send.assert_not_called()
        send.return_value = dict(ok=True, input=False)
        with self.assertRaisesRegex(ValueError, "Allow Input"):
            drive_live.inspect("settings", "settings", send, Mock(), api)
        self.assertEqual(send.call_count, 1)
        send = Mock()
        with self.assertRaisesRegex(ValueError, "unpaired"):
            drive_live.inspect("settings", "settings", send, Mock(side_effect=ValueError("unpaired")), api)
        send.assert_not_called()
        for status in (dict(loom=[dict(screen="settings.passcode")]), dict(hiddenChatOnScreen=True)):
            send = Mock(side_effect=[dict(ok=True, input=True), dict(ok=True, **status)])
            with self.assertRaises(ValueError):
                drive_live.inspect("settings", "settings", send, Mock(), api)
            self.assertEqual(send.call_count, 2)

    @patch("drive_live.time.sleep")
    def test_live_tree(self, sleep):
        calls = []
        def send(payload, timeout):
            cmd = payload["cmd"]
            calls.append(cmd)
            if cmd == "open":
                self.assertEqual(payload["route"], "settings/privacy")
                return dict(ok=True)
            if cmd == "ping":
                return dict(ok=True, input=True)
            page = dict(screen="settings.privacy", window=12)
            if cmd == "tree":
                self.assertEqual(payload["window"], 12)
                page["elements"] = [dict(kind="button", depth=0, id="save", visible=True, path="@0", frame=[1,2,3,4],
                                         text="A\nB", tappable=True)]
            else:
                self.assertEqual(cmd, "screens")
            return dict(ok=True, loom=[page])
        authorize = Mock()
        rows = drive_live.inspect("settings.privacy", "settings/privacy", send, authorize, api, "save")
        self.assertEqual(calls.count("open"), 1)
        self.assertEqual(calls.count("tree"), 3)
        self.assertEqual(authorize.call_count, 2)
        self.assertEqual(len(api.describe(next(api.summary(rows))).splitlines()), 1)


if __name__ == "__main__":
    unittest.main()
