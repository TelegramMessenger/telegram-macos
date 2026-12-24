from pathlib import Path
import plistlib
import sys
import unittest


ROOT = Path(__file__).resolve().parents[2]
TOOLS = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
sys.path[:0] = [str(TOOLS), str(TOOLS / "tests")]

from test_service_entitlements import HARDENED_SANDBOX
from xcode_project import load as load_xcode_project

PROJECT = load_xcode_project(ROOT / "Telegram.xcodeproj/project.pbxproj")
OBJECTS = PROJECT["objects"]


class MediaServiceProjectTests(unittest.TestCase):
    def target(self, name):
        matches = [(key, value) for key, value in OBJECTS.items()
                   if value.get("isa") == "PBXNativeTarget" and value.get("name") == name]
        self.assertEqual(len(matches), 1, name)
        return matches[0]

    def configurations(self, target):
        return {OBJECTS[key]["name"]: OBJECTS[key]["buildSettings"]
                for key in OBJECTS[target["buildConfigurationList"]]["buildConfigurations"]}

    def test_service_is_an_xpc_target(self):
        identifier, target = self.target("MediaDecodeService")
        self.assertIn(identifier, OBJECTS[PROJECT["rootObject"]]["targets"])
        self.assertEqual(target["productType"], "com.apple.product-type.xpc-service")
        self.assertEqual(OBJECTS[target["productReference"]]["path"], "MediaDecodeService.xpc")

    def test_app_builds_the_service(self):
        identifier, _ = self.target("MediaDecodeService")
        _, app = self.target("Telegram")
        dependencies = [OBJECTS[key] for key in app["dependencies"]]
        dependency = next((value for value in dependencies if value.get("target") == identifier), None)
        self.assertIsNotNone(dependency)
        self.assertEqual(OBJECTS[dependency["targetProxy"]]["remoteGlobalIDString"], identifier)

    def test_service_is_embedded_in_contents_xpcservices(self):
        _, target = self.target("MediaDecodeService")
        _, app = self.target("Telegram")
        phases = [OBJECTS[key] for key in app["buildPhases"]]
        phase = next(value for value in phases if value.get("name") == "Embed XPC Services")
        self.assertEqual(phase["dstPath"], "$(CONTENTS_FOLDER_PATH)/XPCServices")
        self.assertEqual(phase["dstSubfolderSpec"], "16")
        self.assertIn(target["productReference"], [OBJECTS[key]["fileRef"] for key in phase["files"]])

    def test_service_entry_point_is_compiled(self):
        _, target = self.target("MediaDecodeService")
        phase = next(OBJECTS[key] for key in target["buildPhases"]
                     if OBJECTS[key]["isa"] == "PBXSourcesBuildPhase")
        sources = [OBJECTS[OBJECTS[key]["fileRef"]]["path"] for key in phase["files"]]
        self.assertEqual(sources, ["main.swift"])
        source = (ROOT / "Telegram-Mac/MediaDecodeService/main.swift").read_text()
        self.assertIn("import MediaDecodeServer", source)
        self.assertIn("MediaDecodeService.run()", source)

    def test_only_hardened_sandbox_entitlements(self):
        path = ROOT / "Telegram-Mac/MediaDecodeService/MediaDecodeService.entitlements"
        self.assertTrue(path.exists())
        self.assertEqual(plistlib.loads(path.read_bytes()), HARDENED_SANDBOX)

    def test_service_info_has_application_lifetime(self):
        path = ROOT / "Telegram-Mac/MediaDecodeService/Info.plist"
        self.assertTrue(path.exists())
        info = plistlib.loads(path.read_bytes())
        self.assertEqual(info["CFBundlePackageType"], "XPC!")
        self.assertEqual(info["XPCService"], {"ProcessType": "Interactive", "ServiceType": "Application", "_ThrottleInterval": 0})

    def test_service_build_configuration(self):
        _, target = self.target("MediaDecodeService")
        configurations = self.configurations(target)
        self.assertEqual(set(configurations), {"Debug", "Release"})
        for configuration in configurations.values():
            self.assertEqual(configuration["PRODUCT_BUNDLE_IDENTIFIER"], "ru.keepcoder.Telegram.MediaDecode")
            self.assertEqual(configuration["ENABLE_HARDENED_RUNTIME"], "YES")
            self.assertEqual(configuration["SWIFT_REFLECTION_METADATA_LEVEL"], "none")
            self.assertEqual(configuration["CODE_SIGN_ENTITLEMENTS"], "Telegram-Mac/MediaDecodeService/MediaDecodeService.entitlements")
            self.assertEqual(configuration["INFOPLIST_FILE"], "Telegram-Mac/MediaDecodeService/Info.plist")
        self.assertEqual(configurations["Release"]["SWIFT_OPTIMIZATION_LEVEL"], "-O")

    def test_client_and_server_products_have_distinct_links(self):
        for name, product in [("Telegram", "MediaDecodeXPC"), ("MediaDecodeService", "MediaDecodeServer")]:
            _, target = self.target(name)
            products = [OBJECTS[key]["productName"] for key in target["packageProductDependencies"]]
            self.assertIn(product, products)
            phase = next(OBJECTS[key] for key in target["buildPhases"]
                         if OBJECTS[key]["isa"] == "PBXFrameworksBuildPhase")
            linked = [OBJECTS[OBJECTS[key]["productRef"]]["productName"] for key in phase["files"]
                      if "productRef" in OBJECTS[key]]
            self.assertIn(product, linked)
            if name == "Telegram":
                self.assertNotIn("MediaDecodeServer", linked)

    def test_package_is_visible_in_packages_group(self):
        references = [key for key, value in OBJECTS.items()
                      if value.get("isa") == "PBXFileReference" and value.get("path") == "packages/MediaDecodeXPC"]
        self.assertEqual(len(references), 1)
        groups = [value for value in OBJECTS.values()
                  if value.get("isa") == "PBXGroup" and value.get("name") == "Packages"]
        self.assertTrue(any(references[0] in group["children"] for group in groups))

    def test_hot_modules_keep_optimization_and_disable_reflection(self):
        settings = (ROOT / "buildbox/swift-optimization.xcconfig").read_text()
        for module in ["MediaDecodeService", "MediaDecodeServer", "MediaDecodeXPC"]:
            self.assertIn(f"TELEGRAM_SWIFT_OPTIMIZATION_{module} = -O", settings)
            self.assertIn(f"TELEGRAM_SWIFT_REFLECTION_{module} = none", settings)

    def test_media_service_prewarms_before_app_main(self):
        source = (ROOT / "Telegram-Mac/app/main.swift").read_text()
        self.assertIn("import MediaDecodeXPC", source)
        self.assertLess(source.index("MediaDecodeClient.shared.prewarm()"), source.index("NSApplicationMain("))

    def test_existing_services_still_build_and_embed(self):
        _, app = self.target("Telegram")
        dependencies = [OBJECTS[key].get("target") for key in app["dependencies"]]
        phase = next(OBJECTS[key] for key in app["buildPhases"]
                     if OBJECTS[key].get("name") == "Embed XPC Services")
        embedded = [OBJECTS[key]["fileRef"] for key in phase["files"]]
        for name in ["CodeHighlightService", "LottieRenderService", "WidgetService", "ModelPreviewService"]:
            identifier, target = self.target(name)
            self.assertIn(identifier, dependencies)
            self.assertIn(target["productReference"], embedded)
            hardened = "YES" if name in ["CodeHighlightService", "LottieRenderService", "WidgetService"] else "NO"
            self.assertEqual(self.configurations(target)["Release"]["ENABLE_HARDENED_RUNTIME"], hardened)


if __name__ == "__main__":
    unittest.main()
