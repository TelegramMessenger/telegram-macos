import pathlib
import plistlib
import sys
import unittest


ROOT = pathlib.Path(__file__).resolve().parents[2]
TOOLS = pathlib.Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
sys.path[:0] = [str(TOOLS), str(TOOLS / "tests")]

from test_service_entitlements import HARDENED_SANDBOX
from xcode_project import load as load_xcode_project


class DocumentIsolationWiringTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.objects = load_xcode_project(ROOT / "Telegram.xcodeproj/project.pbxproj")["objects"]

    def target(self, name):
        matches = [(key, value) for key, value in self.objects.items()
                   if value.get("isa") == "PBXNativeTarget" and value.get("name") == name]
        self.assertEqual(len(matches), 1, name)
        return matches[0]

    def test_service_is_built_and_embedded_by_app(self):
        service_id, service = self.target("DocumentService")
        _, app = self.target("Telegram")
        self.assertEqual(service["productType"], "com.apple.product-type.xpc-service")
        dependencies = [self.objects[value]["target"] for value in app["dependencies"]
                        if "target" in self.objects[value]]
        self.assertIn(service_id, dependencies)
        embedded = [self.objects[file].get("fileRef") for phase in app["buildPhases"]
                    if self.objects[phase].get("name") == "Embed XPC Services"
                    for file in self.objects[phase]["files"]]
        self.assertIn(service["productReference"], embedded)
        products = [self.objects[value]["productName"] for value in service["packageProductDependencies"]]
        self.assertEqual(products, ["DocumentServer"])
        sources = [self.objects[self.objects[file]["fileRef"]]["path"]
                   for phase in service["buildPhases"]
                   if self.objects[phase]["isa"] == "PBXSourcesBuildPhase"
                   for file in self.objects[phase]["files"]]
        self.assertEqual(sources, ["main.swift"])

    def test_service_sources_are_reachable_and_have_no_grammar_resource(self):
        _, service = self.target("DocumentService")
        resources = [file for phase in service["buildPhases"]
                     if self.objects[phase]["isa"] == "PBXResourcesBuildPhase"
                     for file in self.objects[phase]["files"]]
        self.assertEqual(resources, [])
        group = next(key for key, value in self.objects.items()
                     if value.get("isa") == "PBXGroup" and value.get("name") == "DocumentService")
        project = next(value for value in self.objects.values() if value.get("isa") == "PBXProject")
        reachable = set()

        def visit(key):
            if key in reachable:
                return
            reachable.add(key)
            for child in self.objects[key].get("children", []):
                visit(child)

        visit(project["mainGroup"])
        self.assertIn(group, reachable)
        for child in self.objects[group]["children"]:
            self.assertTrue((ROOT / self.objects[group]["path"] / self.objects[child]["path"]).is_file())

    def test_service_configuration_and_sandbox(self):
        _, service = self.target("DocumentService")
        for config in self.objects[service["buildConfigurationList"]]["buildConfigurations"]:
            settings = self.objects[config]["buildSettings"]
            self.assertEqual(settings["SWIFT_OPTIMIZATION_LEVEL"], "-O")
            self.assertEqual(settings["SWIFT_REFLECTION_METADATA_LEVEL"], "none")
            self.assertEqual(settings["MACOSX_DEPLOYMENT_TARGET"], "10.13")
            with (ROOT / settings["CODE_SIGN_ENTITLEMENTS"]).open("rb") as file:
                self.assertEqual(plistlib.load(file), HARDENED_SANDBOX)
        settings = (ROOT / "buildbox/swift-optimization.xcconfig").read_text()
        for target in ["DocumentService", "DocumentServer", "DocumentXPC"]:
            self.assertIn(f"TELEGRAM_SWIFT_OPTIMIZATION_{target} = -O", settings)
            self.assertIn(f"TELEGRAM_SWIFT_REFLECTION_{target} = none", settings)

    def test_automatic_recognition_uses_async_service(self):
        path = ROOT / "packages/OnDeviceSpeech/Sources/OnDeviceSpeech/TextRecognizing/TextRecognizing.swift"
        source = path.read_text().split("public static func recognize(", 1)[1]
        self.assertNotIn("VNImageRequestHandler", source)
        self.assertNotIn("VNRecognizeTextRequest", source)
        self.assertNotIn("VNDetectBarcodesRequest", source)
        self.assertIn("documentClient.recognize", source)
        self.assertNotIn("DispatchSemaphore", source)
        self.assertNotIn(".wait(", source)
        manifest = (ROOT / "packages/OnDeviceSpeech/Package.swift").read_text()
        self.assertIn('.product(name: "DocumentXPC", package: "DocumentXPC"', manifest)

    def test_short_native_requests_have_an_independent_sandbox_process(self):
        service_id, service = self.target("DocumentFastService")
        _, app = self.target("Telegram")
        self.assertIn(service_id, [self.objects[value].get("target") for value in app["dependencies"]])
        embedded = [self.objects[file].get("fileRef") for phase in app["buildPhases"]
                    if self.objects[phase].get("name") == "Embed XPC Services"
                    for file in self.objects[phase]["files"]]
        self.assertIn(service["productReference"], embedded)
        self.assertEqual([self.objects[value]["productName"] for value in service["packageProductDependencies"]], ["DocumentServer"])
        for config in self.objects[service["buildConfigurationList"]]["buildConfigurations"]:
            settings = self.objects[config]["buildSettings"]
            self.assertEqual(settings["PRODUCT_BUNDLE_IDENTIFIER"], "ru.keepcoder.Telegram.DocumentFast")
            self.assertEqual(settings["SWIFT_OPTIMIZATION_LEVEL"], "-O")
            self.assertEqual(settings["SWIFT_REFLECTION_METADATA_LEVEL"], "none")
            with (ROOT / settings["CODE_SIGN_ENTITLEMENTS"]).open("rb") as file:
                self.assertEqual(plistlib.load(file), HARDENED_SANDBOX)


if __name__ == "__main__":
    unittest.main()
