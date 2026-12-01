import importlib.util
from pathlib import Path
import unittest


spec = importlib.util.spec_from_file_location("media_lab_entitlements", Path(__file__).with_name("verify_entitlements.py"))
entitlements = importlib.util.module_from_spec(spec)
spec.loader.exec_module(entitlements)


class EntitlementTests(unittest.TestCase):
    def test_sandbox_only_is_accepted(self):
        self.assertTrue(entitlements.accepted({"com.apple.security.app-sandbox": True}))

    def test_missing_sandbox_is_rejected(self):
        self.assertFalse(entitlements.accepted({}))

    def test_disabled_sandbox_is_rejected(self):
        self.assertFalse(entitlements.accepted({"com.apple.security.app-sandbox": False}))

    def test_sandbox_value_must_be_boolean(self):
        self.assertFalse(entitlements.accepted({"com.apple.security.app-sandbox": 1}))

    def test_network_entitlement_is_rejected(self):
        self.assertFalse(entitlements.accepted({"com.apple.security.app-sandbox": True, "com.apple.security.network.client": True}))

    def test_unsigned_debug_entitlement_is_rejected(self):
        self.assertFalse(entitlements.accepted({"com.apple.security.app-sandbox": True, "com.apple.security.get-task-allow": True}))


if __name__ == "__main__":
    unittest.main()
