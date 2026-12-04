import Cocoa
import TGUIKit
import Localization
import TelegramUtils
import LocalAgent

extension AIAssistantService {
    public static func openHarness(section: String?) {
        if let section, NSWorkspace.shared.urlForApplication(withBundleIdentifier: harnessBundleIdentifier) != nil, let url = URL(string: "agent-harness://open/\(section)") {
            NSWorkspace.shared.open(url)
        } else {
            openHarness()
        }
    }

    public static func openHarness(connect: Bool = false) {
        if connect, NSWorkspace.shared.urlForApplication(withBundleIdentifier: harnessBundleIdentifier) != nil, let url = URL(string: "agent-harness://connect") {
            NSWorkspace.shared.open(url)
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: harnessBundleIdentifier) {
            NSWorkspace.shared.open(url)
        } else {
            showModalText(for: mainWindow, text: L.aiAssistant.settingsControllerDictatorNotInstalled)
        }
    }
}
