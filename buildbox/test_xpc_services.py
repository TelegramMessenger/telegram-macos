import io
import plistlib
import runpy
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stderr
from pathlib import Path
from unittest.mock import patch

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

    def test_codesign_failure_preserves_text_and_bytes_diagnostics(self):
        for stderr, expected in (
            ("signature check failed", "signature check failed"),
            (b"signature check failed", "signature check failed"),
            (None, "returned non-zero exit status 1"),
        ):
            with self.subTest(stderr=stderr):
                error = subprocess.CalledProcessError(1, ["codesign"], stderr=stderr)
                captured = io.StringIO()
                globals_map = signing["main"].__globals__
                with patch.dict(globals_map, {"check_services": lambda *a: (_ for _ in ()).throw(error)}), \
                        patch.object(sys, "argv", ["xpc-services.py", "verify", "App.app", "."]), \
                        redirect_stderr(captured):
                    with self.assertRaises(SystemExit) as exited:
                        signing["main"]()
                self.assertEqual(exited.exception.code, 1)
                self.assertIn(expected, captured.getvalue())

    def test_invalid_xpc_service_plist_structure_has_clear_error(self):
        entitlements = plistlib.dumps(signing["SANDBOX"])
        service = Path("A.xpc")
        for xpc_value in ("Application", [], True, {}):
            with self.subTest(xpc_value=xpc_value):
                info = plistlib.dumps({
                    "CFBundlePackageType": "XPC!",
                    "CFBundleExecutable": "A",
                    "XPCService": xpc_value,
                })
                globals_map = signing["check_services"].__globals__
                with patch.dict(globals_map, {"bundle_services": lambda *a: [service]}), \
                        patch.object(Path, "read_bytes", side_effect=[entitlements, info]), \
                        patch.dict(globals_map, {"run": lambda *a: b""}) as patched_run:
                    with self.assertRaisesRegex(ValueError, "not an Application XPC service"):
                        signing["check_services"](Path("App.app"), Path("."))


if __name__ == "__main__":
    unittest.main()
