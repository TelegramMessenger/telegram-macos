import json
import os
import runpy
import tempfile
import time
import unittest
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from unittest.mock import Mock, patch

tgdev = runpy.run_path(str(Path(__file__).with_name("tgdev")))
send = tgdev["send"]


class FlingTests(unittest.TestCase):
    def test_events_file_is_written_in_both_output_modes(self) -> None:
        events = {
            "log": [{"phase": "began"}],
            "samples": [{"rows": []}],
            "viewport": [0, 0, 640, 480],
        }
        response = {"ok": True, **events}
        main = tgdev["main"]

        for raw in (False, True):
            with self.subTest(raw=raw), tempfile.TemporaryDirectory() as directory:
                path = Path(directory) / "events.json"
                argv = ["tgdev", *(["--json"] if raw else []), "fling", "--sample", "--events", str(path)]
                stdout = StringIO()
                with (
                    patch("sys.argv", argv),
                    patch.dict(main.__globals__, send=Mock(return_value=response.copy())),
                    redirect_stdout(stdout),
                ):
                    main()

                expected = response
                if not raw:
                    expected = {
                        "ok": True,
                        "viewport": events["viewport"],
                        "eventsPath": os.path.abspath(path),
                        "sampleCount": 1,
                    }
                self.assertEqual(json.loads(stdout.getvalue()), expected)
                self.assertTrue(path.is_file())
                self.assertEqual(json.loads(path.read_text(encoding="utf-8")), events)


def inspect(cmd, **args):
    response = send(dict(cmd=cmd, **args), 10)
    if not response["ok"]:
        raise AssertionError(response)
    return response


def wait_for(read):
    deadline = time.monotonic() + 8
    while time.monotonic() < deadline:
        result = read()
        if result:
            return result
        time.sleep(0.1)
    raise AssertionError(f"Timed out waiting for {read.__name__}")


def screen(name):
    return next((s for s in inspect("screens")["loom"] if s["screen"] == name), None)


isolated = unittest.skipUnless(os.getenv("TG_ISOLATED_PROFILE") and not (os.getenv("TGDEV_PROFILE") or os.getenv("TGDEV_INFO")), "Run with the isolated offline seed in each skin")


@isolated
class GalleryTests(unittest.TestCase):
    def test_photo_click_opens_viewer_and_escape_restores_chat(self):
        self.open_media(2)

    def test_clicking_the_second_history_photo_opens_the_viewer(self):
        self.open_media(3)

    def test_gif_click_opens_viewer_and_escape_restores_chat(self):
        self.open_media(5)

    def open_media(self, message):
        inspect("open", route=f"message:user:7770002:{message}")
        main = wait_for(lambda: screen("chat.screen"))["window"]

        caption = {2: "A photo", 3: "Second photo"}.get(message)

        def media_point():
            for view in inspect("tree", window=main)["loom"]:
                elements = view["elements"]
                for index, element in enumerate(elements):
                    if element["kind"] != "image":
                        continue
                    x, y, width, height = element["frame"]
                    if width < 150 or height < 100 or y < 0 or element.get("offscreen"):
                        continue
                    if caption and not any(e.get("text") == caption for e in elements[index+1:index+4]):
                        continue
                    if message == 5 and width != height:
                        continue
                    return [x + width / 2, y + height / 2]

        inspect("click", window=main, point=wait_for(media_point))
        controls = wait_for(lambda: screen("gallery.controls"))
        window = controls["window"]
        self.assertNotEqual(window, main)

        def visible_controls():
            return any(e.get("id") == "zoomIn" and e.get("tappable") and not e.get("offscreen")
                       for view in inspect("tree", window=window)["loom"] for e in view["elements"])

        wait_for(visible_controls)
        inspect("key", window=window, key="escape")
        wait_for(lambda: all(w["id"] != window for w in inspect("windows")["windows"]))
        self.assertEqual(inspect("screens")["chat"], 7770002)
        inspect("key", window=main, key="escape")
        wait_for(lambda: inspect("screens")["navigation"]["depth"] == 1)
        self.assertIsNone(screen("chatlist.search"))


def items(window):
    return {e["id"]: e["frame"] for view in inspect("tree", window=window)["loom"]
            for e in view["elements"] if e.get("id") and not e.get("offscreen")}


def click(window, frame):
    x, y, width, height = frame
    inspect("click", window=window, point=[x + width / 2, y + height / 2])


@isolated
class SettingsTabsTests(unittest.TestCase):
    def setUp(self):
        inspect("open", route="settings")
        self.window = wait_for(lambda: screen("settings.root"))["window"]
        frames = items(self.window)
        tabs = sorted(frame for key, frame in frames.items() if key.startswith("tabs.item."))
        if len(tabs) not in (4, 5):
            self.skipTest("Requires the default built-in tab layout")
        self.tabs = tabs
        time.sleep(0.45)
        x, y, width, height = screen("settings.root")["frame"]
        point = [x + width / 2, y + height / 2]
        inspect("scroll", window=self.window, point=point, dy=height * 2)
        inspect("scroll", window=self.window, point=point, dy=-160)

    def switch_to_chats(self):
        click(self.window, self.tabs[-2])
        wait_for(lambda: screen("widget.emptychat") and not inspect("screens")["modals"])
        self.assertEqual(inspect("screens")["navigation"]["depth"], 1)

    def check_repeated_result(self, query, result_id, destination):
        click(self.window, wait_for(lambda: items(self.window).get("data")))
        wait_for(lambda: screen("settings.data_storage"))
        depth = inspect("screens")["navigation"]["depth"]
        click(self.window, wait_for(lambda: items(self.window).get("search")))
        inspect("type", window=self.window, text=query)
        for _ in range(2):
            click(self.window, wait_for(lambda: items(self.window).get(str(result_id))))
            wait_for(lambda: screen(destination))
            time.sleep(0.45)
        self.assertEqual(inspect("screens")["navigation"]["depth"], depth + 1)
        inspect("back", window=self.window)
        wait_for(lambda: screen("settings.data_storage"))
        inspect("key", window=self.window, key="escape")
        wait_for(lambda: "data" in items(self.window))

    def test_opening_power_saving_twice_needs_only_one_back(self):
        self.check_repeated_result("power", 16 << 32, "settings.litemode")  # general(0)

    def test_opening_network_usage_twice_needs_only_one_back(self):
        self.check_repeated_result("network", (8 << 32) | 4, "settings.network_usage")  # data(4)

    def test_switch_from_privacy(self):
        click(self.window, wait_for(lambda: items(self.window).get("privacy")))
        wait_for(lambda: screen("settings.privacy"))
        self.switch_to_chats()

    def test_switch_from_data_to_news(self):
        if len(self.tabs) != 5:
            self.skipTest("Seed a new isolated profile with TG_OFFLINE_SEED_TABS=1")
        click(self.window, wait_for(lambda: items(self.window).get("data")))
        wait_for(lambda: screen("settings.data_storage"))
        click(self.window, self.tabs[2])
        wait_for(lambda: screen("news.reader"))
        self.switch_to_chats()

    def test_switch_from_wallet(self):
        wallet = items(self.window).get("wallet")
        if not wallet:
            self.skipTest("Requires an isolated account with Wallet available")
        click(self.window, wallet)
        wait_for(lambda: screen("wallet.home"))
        self.switch_to_chats()


if __name__ == "__main__":
    unittest.main()
