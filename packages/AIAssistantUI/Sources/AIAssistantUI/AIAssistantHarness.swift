import InputDataUI
import Foundation
import PlatformServices
import TelegramUtils
import LocalAgent

extension AIAssistantService {
    public static func openHarness(section: String?) {
        if let section, Platform.current.workspace.urlForApplication(withBundleIdentifier: harnessBundleIdentifier) != nil, let url = URL(string: "agent-harness://open/\(section)") {
            Platform.current.workspace.open(url)
        } else {
            openHarness()
        }
    }

    public static func openHarness(connect: Bool = false) {
        if connect, Platform.current.workspace.urlForApplication(withBundleIdentifier: harnessBundleIdentifier) != nil, let url = URL(string: "agent-harness://connect") {
            Platform.current.workspace.open(url)
        } else if let url = Platform.current.workspace.urlForApplication(withBundleIdentifier: harnessBundleIdentifier) {
            Platform.current.workspace.open(url)
        } else {
            LoomAppUI.toast(L.aiAssistant.settingsControllerDictatorNotInstalled, for: InputDataUIHooks.shared.mainWindow())
        }
    }
}
