import pathlib
import unittest


ROOT = pathlib.Path(__file__).resolve().parents[2]


class DetachedWindowBindingsTests(unittest.TestCase):
    def test_detached_window_resolves_the_live_main_window(self):
        source = (ROOT / "Telegram-Mac/account/SupportAccountContext.swift").read_text()
        bindings = source.split("context.bindings = AccountContextBindings(", 1)[1].split("globalSearch:", 1)[0]
        self.assertNotIn("parent.", bindings)
        self.assertIn("appDelegate?.accountContext(for: key.accountId)", bindings)


if __name__ == "__main__":
    unittest.main()
