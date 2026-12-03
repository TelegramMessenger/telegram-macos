#if DEBUG
import Cocoa
import TGUIKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TelegramTheme

public final class EncryptedExportLab {
    private let window: Window
    private let box: ExportPasswordBox
    private weak var readyController: LoomModalController?

    public init(window: Window, password: String, pasteboard: NSPasteboard) {
        self.window = window
        self.box = ExportPasswordBox(password: password, pasteboard: pasteboard)
    }

    public var copied: Bool {
        return box.copied
    }

    public func copyPassword() {
        copyExportPassword(box, window: window)
    }

    public func showProgress(peerTitle: String) {
        guard let environment = InputDataUIHooks.shared.loomEnvironment(theme) else { return }
        let box = self.box
        let window = self.window
        let update = ChatExportUpdate.progress(processed: 1240, total: 3100, stage: "", media: ChatExportMediaProgress(name: "IMG_2041.jpg", progress: 0.4))
        let state = ExportProgressLoomLibrary.chatState(update, peerTitle: peerTitle, downloadsMedia: true, password: true)
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("exportProgress.state") { _, _, publish in
            publish(state)
            return {}
        }
        libraries.implementAction("exportProgress.cancel") { _, _ in }
        libraries.implementAction("exportProgress.copyPassword") { [weak window] _, _ in
            if let window {
                copyExportPassword(box, window: window)
            }
        }
        let media: LoomNativeControlFactory = { element, _ in
            element.style.image == "export:password" ? EncryptedExportReadyLoomLibrary.PasswordTextControl(box: box) : nil
        }
        guard let modal = LoomScreens.make(.bundled(id: "chat.export.progress", bundle: .module), environment: environment, account: nil, libraries: libraries, media: media) as? ModalViewController else { return }
        showModal(with: modal, for: window, animated: false)
    }

    public func showReady(folderURL: URL) {
        let environment = InputDataUIHooks.shared.loomEnvironment(theme)
        guard let ready = encryptedExportReady(context: nil, box: box, folderURL: folderURL, environment: environment, window: window) else { return }
        readyController = ready
        showModal(with: ready, for: window, animated: false)
    }

    public func pressDone() {
        _ = readyController?.screen.handle("primary")
    }

    public var isShowingModals: Bool {
        return hasModals(window)
    }

    public func closeAll() {
        closeAllModals(window: window)
        readyController?.close()
    }
}
#endif
