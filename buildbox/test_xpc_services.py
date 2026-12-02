import runpy
import tempfile
import unittest
from pathlib import Path

signing = runpy.run_path(str(Path(__file__).with_name("xpc-services.py")))


class XPCServiceSigningTests(unittest.TestCase):
    def test_required_helpers_must_be_in_main_application(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory)
            main = app / "Contents/XPCServices"
            extension = app / "Contents/PlugIns/TelegramShare.appex/Contents/XPCServices"
            main.mkdir(parents=True)
            extension.mkdir(parents=True)
            (main / "LoomAssetService.xpc").mkdir()
            (extension / "LoomCMSVerifier.xpc").mkdir()
            with self.assertRaisesRegex(ValueError, "Missing required XPC"):
                signing["bundle_services"](app)
            (main / "LoomCMSVerifier.xpc").mkdir()
            self.assertEqual(len(signing["bundle_services"](app)), 3)

    def test_reject_parent_entitlements_and_missing_enhanced_security(self):
        helper = Path("LoomAssetService.xpc")
        allowed = signing["SANDBOX"]
        signing["require_entitlements"](allowed, helper)
        for key in ["com.apple.security.inherit", "com.apple.security.network.client", "com.apple.security.application-groups"]:
            with self.assertRaisesRegex(ValueError, "unexpected entitlement"):
                signing["require_entitlements"](dict(allowed, **{key: True}), helper)
        reduced = allowed.copy()
        del reduced["com.apple.security.hardened-process.hardened-heap"]
        with self.assertRaisesRegex(ValueError, "missing its Enhanced Security"):
            signing["require_entitlements"](reduced, helper)


if __name__ == "__main__":
    unittest.main()
