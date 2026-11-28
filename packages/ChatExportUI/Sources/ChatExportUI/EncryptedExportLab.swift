#if DEBUG
import Cocoa
import TGUIKit
import SwiftSignalKit
import InputDataUI
import TelegramTheme

public final class EncryptedExportLab {
    private let window: Window
    private let box: ExportPasswordBox
    private var readyDone: (() -> Void)?
    private weak var readyController: InputDataModalController?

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
        let box = self.box
        let window = self.window
        let update = ChatExportUpdate.progress(processed: 1240, total: 3100, stage: "", media: ChatExportMediaProgress(name: "IMG_2041.jpg", progress: 0.4))
        let signal = box.copiedSignal |> deliverOnPrepareQueue |> map { copied in
            return InputDataSignalValue(entries: chatExportProgressEntries(update: update, peerTitle: peerTitle, downloadsMedia: true, passwordBox: box, copyPassword: {
                copyExportPassword(box, window: window)
            }))
        }
        let controller = InputDataController(dataSignal: signal, title: "Exporting Chat", hasDone: false)
        let modal = InputDataModalController(controller, modalInteractions: ModalInteractions(acceptTitle: "Cancel", accept: {}, singleButton: true, customTheme: {
            .init(accent: theme.colors.redUI)
        }))
        showModal(with: modal, for: window, animated: false)
    }

    public func showReady(folderURL: URL) {
        let ready = encryptedExportReady(window: window, box: box, folderURL: folderURL)
        readyDone = ready.done
        readyController = ready.controller
        showModal(with: ready.controller, for: window, animated: false)
    }

    public func pressDone() {
        readyDone?()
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
