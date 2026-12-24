import plistlib
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "tools"))

from xcode_project import load as load_xcode_project

HARDENED = "com.apple.security.hardened-process"
SANDBOX = {"com.apple.security.app-sandbox": True}
HARDENED_SANDBOX = {
    **SANDBOX,
    HARDENED: True,
    f"{HARDENED}.checked-allocations": True,
    f"{HARDENED}.dyld-ro": True,
    f"{HARDENED}.enhanced-security-version-string": "2",
    f"{HARDENED}.hardened-heap": True,
    f"{HARDENED}.platform-restrictions-string": "2",
}
WITHOUT_HARDENING = {"CallsMediaHelper"}


class ServiceEntitlementsTests(unittest.TestCase):
    def test_every_xpc_service_has_exactly_its_sandbox(self):
        objects = load_xcode_project(ROOT / "Telegram.xcodeproj/project.pbxproj")["objects"]
        services = [value for value in objects.values() if value.get("isa") == "PBXNativeTarget"
                    and value["productType"] == "com.apple.product-type.xpc-service"]
        self.assertLess(WITHOUT_HARDENING, {service["name"] for service in services})
        for service in services:
            expected = SANDBOX if service["name"] in WITHOUT_HARDENING else HARDENED_SANDBOX
            for key in objects[service["buildConfigurationList"]]["buildConfigurations"]:
                with self.subTest(service=service["name"], configuration=objects[key]["name"]):
                    path = ROOT / objects[key]["buildSettings"]["CODE_SIGN_ENTITLEMENTS"]
                    self.assertEqual(plistlib.loads(path.read_bytes()), expected)


if __name__ == "__main__":
    unittest.main()
