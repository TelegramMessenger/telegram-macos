import importlib.util
import json
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import unittest
from types import SimpleNamespace
from unittest.mock import patch

from build import ROOT, UPDATER, declaration
from test_review_regressions import adapter
import windows


class StateDeliveryTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.build = tempfile.TemporaryDirectory(prefix="update-state-delivery-")
        cls.addClassCleanup(cls.build.cleanup)
        output = Path(cls.build.name)
        main = output / "main.swift"
        main.write_text(Path(__file__).with_name("StateDeliveryTests.swift").read_text())
        cls.binary = output / "state-delivery"
        compiled = subprocess.run(["xcrun", "swiftc", "-O", "-module-cache-path", str(output / "modules"), str(Path(__file__).with_name("Stubs.swift")), str(main), "-o", str(cls.binary)], capture_output=True, text=True)
        if compiled.returncode:
            raise AssertionError(compiled.stdout + compiled.stderr)

    def invoke(self, mode):
        result = subprocess.run([str(self.binary), mode], capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result.stdout

    def test_state_is_delivered_before_set_returns(self):
        self.invoke("synchronous")

    def test_subscriber_immediately_receives_latest_state(self):
        self.invoke("replay")

    def test_repeated_states_follow_promise_policy(self):
        self.invoke("repeated")

    def test_disposal_during_delivery_stops_later_states(self):
        self.invoke("dispose")

    def test_reentrant_install_preserves_subscriber_registration_order(self):
        self.invoke("reentrant")

    def test_baseline_quit_delivers_installing_before_immediate_exit(self):
        states = json.loads(self.invoke("quit"))
        self.assertEqual(states, ["initializing", "loading", "unarchiving", "readyToInstall", "installing"])


class UserInterfaceTests(unittest.TestCase):
    def test_unavailable_window_enumeration_cannot_claim_no_windows(self):
        graphics = SimpleNamespace(CGWindowListCopyWindowInfo=lambda options, relative: None)
        with patch.object(windows, "window_api", return_value=(graphics, None)):
            with self.assertRaisesRegex(ValueError, "window enumeration unavailable"):
                windows.read_windows()

    def test_app_sources_never_reference_standard_sparkle_ui(self):
        for path in (ROOT / "Telegram-Mac").rglob("*"):
            if path.suffix in (".swift", ".m", ".h", ".xib"):
                self.assertIsNone(re.search(r"\bSPUStandard\w*", path.read_text()), str(path))

    def test_framework_and_privileged_helper_have_no_ui_resources(self):
        spec = importlib.util.spec_from_file_location("ui_project", ROOT / "buildbox/sparkle2/project.py")
        generator = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(generator)
        checked_in = plistlib.loads((ROOT / "core-xprojects/Sparkle2/Sparkle.xcodeproj/project.pbxproj").read_bytes())
        for project in (checked_in, generator.make_project()):
            objects = project["objects"]
            for target in (value for value in objects.values() if value.get("isa") == "PBXNativeTarget" and value.get("name") in ("Sparkle", "Installer Progress")):
                for configuration in objects[target["buildConfigurationList"]]["buildConfigurations"]:
                    self.assertEqual(objects[configuration]["buildSettings"].get("SPARKLE_BUILD_UI_BITS"), "0")
                for phase in target["buildPhases"]:
                    if objects[phase]["isa"] == "PBXResourcesBuildPhase":
                        self.assertEqual(objects[phase]["files"], [])

    def test_privileged_progress_request_cannot_activate_or_display_ui(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            adapter().prepare(output)
            method = declaration((output / "InstallerProgressAppController.m").read_text(), r"^- \(void\)showProgress$")
            source = output / "main.m"
            source.write_text('''#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
static int presentations;
static OSStatus RecordTransform(const ProcessSerialNumber *psn, ProcessApplicationTransformState state) { presentations++; return noErr; }
#define TransformProcessType RecordTransform
@interface SUApplicationInfo : NSObject
+ (NSImage *)bestIconForHost:(id)host;
@end
@implementation SUApplicationInfo
+ (NSImage *)bestIconForHost:(id)host { return nil; }
@end
@interface Probe : NSObject
@property NSImage *applicationIconImage;
- (void)activate;
- (void)activateIgnoringOtherApps:(BOOL)flag;
- (void)installerProgressShouldDisplayWithHost:(id)host;
@end
@implementation Probe
- (void)activate { presentations++; }
- (void)activateIgnoringOtherApps:(BOOL)flag { presentations++; }
- (void)installerProgressShouldDisplayWithHost:(id)host { presentations++; }
@end
@interface Controller : NSObject
@end
@implementation Controller {
    BOOL _willTerminate;
    Probe *_application;
    Probe *_delegate;
    id _oldHost;
}
- (instancetype)init {
    self = [super init];
    _application = [Probe new];
    _delegate = [Probe new];
    return self;
}
''' + method + '''
@end
int main(void) {
    Controller *controller = [Controller new];
    [controller showProgress];
    dispatch_async(dispatch_get_main_queue(), ^{ exit(presentations == 0 ? 0 : 1); });
    [[NSRunLoop mainRunLoop] run];
    return 2;
}
''')
            binary = output / "progress-test"
            compiled = subprocess.run(["xcrun", "clang", "-fobjc-arc", "-framework", "Cocoa", "-framework", "ApplicationServices", str(source), "-o", str(binary)], capture_output=True, text=True)
            self.assertEqual(compiled.returncode, 0, compiled.stdout + compiled.stderr)
            result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, "privileged helper presented Sparkle UI")

    def test_install_reply_always_suppresses_external_progress(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            adapter().prepare(output)
            method = declaration((output / "SPUInstallerDriver.m").read_text(), r"^- \(void\)installWithToolAndRelaunch:")
            self.assertIn("showUI = NO;", method)
            self.assertLess(method.index("showUI = NO;"), method.index("if (showUI)"))

    def test_privileged_agent_does_not_instantiate_a_window_controller(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            adapter().prepare(output)
            project = plistlib.loads((ROOT / "core-xprojects/Sparkle2/Sparkle.xcodeproj/project.pbxproj").read_bytes())
            objects = project["objects"]
            target = next(value for value in objects.values() if value.get("isa") == "PBXNativeTarget" and value.get("name") == "Installer Progress")
            references = [objects[objects[key]["fileRef"]] for phase in target["buildPhases"] if objects[phase]["isa"] == "PBXSourcesBuildPhase" for key in objects[phase]["files"]]
            self.assertFalse(any(Path(reference.get("path", "")).name in ("ShowInstallerProgress.m", "SUStatusController.m") for reference in references))
            main = output / "InstallerAgentMain.m"
            self.assertTrue(main.exists())
            self.assertNotIn("ShowInstallerProgress", main.read_text())


if __name__ == "__main__":
    unittest.main()
