import time
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import fixtures
import launcher


class ForumHistory(unittest.TestCase):
    def test_spoiler_keeps_its_message_row_in_topic_history(self):
        args = SimpleNamespace(app=None, action="open", count=1, only=["text"], without=[], hard=False, night=False, channel=False)
        with patch.object(fixtures, "RECIPES", [dict(kind="text", text="secret")]):
            launcher.launch(args, 0)
        self.addCleanup(launcher.stop)
        for _ in range(12):
            pages = launcher.dev("tree", "--tokens", 60000)["loom"]
            rows = next((page["elements"] for page in pages if any(item.get("id") == "history" for item in page["elements"])), [])
            if any(item.get("id") == "reaction-stars" for item in rows):
                self.assertTrue(any(item.get("text") == "secret" for item in rows))
                return
            time.sleep(0.2)
        self.fail("Forum message lost its reaction strip and interactive text")


if __name__ == "__main__":
    unittest.main()
