import json
import subprocess
import time
from types import SimpleNamespace
import unittest

import launcher


class AvatarVideo(unittest.TestCase):
    def test_list_video_follows_the_portrait_and_leaves_the_story_ring_clear(self):
        def frames(lite):
            args = ["tools/loom/loom", "drive", "chatlist.list", "--case", "portraits", "--frames", "--json",
                    "--state", json.dumps({"liteAnimations": lite})]
            return {item["id"]: item["frame"] for item in json.loads(subprocess.check_output(args, cwd=launcher.ROOT))["elements"]}

        playing = frames(False)
        self.assertEqual(playing["video-plain"], playing["avatar-plain"])
        x, y, width, height = playing["avatar-ring"]
        self.assertEqual(playing["video-ring"], [x + 3, y + 3, width - 6, height - 6])
        still = frames(True)
        self.assertNotIn("video-plain", still)
        self.assertNotIn("video-ring", still)

    def test_static_header_avatar_opens_profile(self):
        with launcher.session(SimpleNamespace(app=None, action="open", count=2, only=["text"], without=[], hard=False, night=False, channel=False), 0):
            launcher.dev("open", "chat:7771007")
            for _ in range(15):
                pages = launcher.dev("tree", "--tokens", 60000)["loom"]
                if any(e.get("id") == "title|title" and e.get("text") == "Station 8" for p in pages for e in p["elements"]):
                    break
                time.sleep(0.2)
            else:
                self.fail("Station 8 chat did not open")
            launcher.dev("click", "--id", "title|avatar")
            for _ in range(15):
                screens = [p.get("screen") for p in launcher.dev("screens")["loom"]]
                if "peer.info.page" in screens or "gallery.controls" in screens:
                    break
                time.sleep(0.2)
            self.assertIn("peer.info.page", screens)

    def test_cached_portrait_reaches_chat_and_profile_offline(self):
        with launcher.session(SimpleNamespace(app=None, action="open", count=2, only=["text"], without=[], hard=False, night=False, channel=False), 0):
            for route, name in [("chat:7771000", "avatar.video"), ("profile:7771000", "peerHeader:avatar:video")]:
                launcher.dev("open", route)
                for _ in range(15):
                    pages = launcher.dev("tree", "--tokens", 60000)["loom"]
                    if any(e.get("id") == name and not e.get("offscreen") for p in pages for e in p["elements"]):
                        break
                    time.sleep(0.2)
                else:
                    self.fail(f"No cached video on {route}")


if __name__ == "__main__":
    unittest.main()
