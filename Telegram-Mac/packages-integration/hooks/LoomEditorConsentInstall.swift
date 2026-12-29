import Cocoa
import InputDataUI
import LoomCore
import LoomTools
import LoomUI
import SettingsUI

enum LoomEditorPermissions {
    private static var sheets: [ObjectIdentifier: LoomEmbeddedScreen] = [:]

    static func review(_ editor: LoomConsentSubject, _ state: [String: Value], _ approved: @escaping () -> Void) {
        guard let window = editor.window, window.attachedSheet == nil, let entry = LoomScreenRegistry.entry("developer.loomconsent") else { return }
        guard let screen = LoomEmbeddedScreen(entry.source, environment: telegramLoomUI, account: nil, frame: NSRect(x: 0, y: 0, width: 460, height: 540), state: state) else { return }
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 540), styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        sheet.contentView = screen.view
        let id = ObjectIdentifier(sheet)
        screen.onEvent = { [weak window, weak sheet] name, _ in
            guard name == "accept" || name == "cancel", let sheet else { return }
            window?.endSheet(sheet)
            sheets[id] = nil
            guard name == "accept" else { return }
            approved()
        }
        sheets[id] = screen
        window.beginSheet(sheet)
    }
}
