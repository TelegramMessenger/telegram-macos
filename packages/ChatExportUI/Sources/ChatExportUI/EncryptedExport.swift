import Localization
import Cocoa
import TGUIKit
import SwiftSignalKit
import InputDataUI
import AlertsUI
import GeneralRows
import TelegramTheme
import ApiCredentials
import ExportArchive

var exportStagingRoot: URL {
    let container = ApiEnvironment.containerURL ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    return container.appendingPathComponent("ExportStaging.noindex", isDirectory: true)
}

func sweepExportStaging() {
    DispatchQueue.global(qos: .utility).async {
        ExportStagingDirectory.sweep(root: exportStagingRoot)
    }
}

func makeExportPassword() -> String? {
    return try? ExportPassword.generate()
}

enum EncryptedExportResult {
    case exported(URL)
    case cancelled
    case exportFailed
    case failed(String)
}

private func byteCountText(_ value: Int64) -> String {
    return ByteCountFormatter.string(fromByteCount: max(0, value), countStyle: .file)
}

func encryptedExportErrorText(_ error: ExportArchiveError) -> String {
    switch error {
    case let .insufficientSpace(required, available):
        return strings().encryptedExportInsufficientSpace(byteCountText(required), byteCountText(available))
    case .lowDiskSpace:
        return strings().encryptedExportLowDiskSpace
    case .cancelled:
        return strings().encryptedExportCancelled
    default:
        if error.isDiskFull {
            return strings().encryptedExportDiskFull
        }
        if error.isPermissionDenied {
            return strings().encryptedExportFolderPermissionDenied
        }
        if case .notADirectory = error {
            return strings().encryptedExportFolderUnavailable
        }
        if case let .io(_, _, code) = error, code == ENOENT {
            return strings().encryptedExportFolderUnavailable
        }
        return strings().encryptedExportCreationFailed
    }
}

func encryptedExportStagingErrorText(_ error: ExportArchiveError) -> String {
    if error.isDiskFull {
        return strings().encryptedExportPreparationDiskFull
    }
    if case .io(operation: "mkdir", _, _) = error {
        return strings().encryptedExportPrivateFolderFailed
    }
    return strings().encryptedExportReadFailed
}

func encryptedExportMissingPasswordText() -> String {
    return strings().encryptedExportPasswordCreationFailed
}

func runEncryptedExport(destinationPath: String, folderName: String, password: String, cancelled: Atomic<Bool>, produce: (URL) -> Bool, progress: @escaping (Float) -> Void) -> EncryptedExportResult {
    let outcome = EncryptedExportJob.run(stagingRoot: exportStagingRoot, destinationDirectory: URL(fileURLWithPath: destinationPath, isDirectory: true), folderName: folderName, password: password, isCancelled: {
        return cancelled.with { $0 }
    }, produce: produce, progress: { fraction in
        progress(Float(fraction))
    })
    switch outcome {
    case let .exported(url):
        return .exported(url)
    case .cancelled:
        return .cancelled
    case .exportFailed:
        return .exportFailed
    case let .stagingFailed(error):
        return .failed(encryptedExportStagingErrorText(error))
    case let .failed(error):
        return .failed(encryptedExportErrorText(error))
    }
}

func encryptingProgressText(_ fraction: Float) -> String {
    let percent = max(0, min(100, Int(fraction * 100)))
    return strings().encryptedExportEncrypting("\(percent)%")
}

func encryptExportSwitchTitle() -> String {
    return strings().encryptedExportEncryptExport
}

func encryptExportSwitchInfo(_ enabled: Bool) -> String {
    if enabled {
        return strings().encryptedExportEncryptedDescription
    }
    return strings().encryptedExportRegularDescription
}

final class ExportPasswordBox {
    let password: String
    private let pasteboard: NSPasteboard
    private let copiedState = Atomic<Bool>(value: false)
    private let copiedPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    private let revealedState = Atomic<Bool>(value: false)

    init(password: String, pasteboard: NSPasteboard = .general) {
        self.password = password
        self.pasteboard = pasteboard
    }

    var copied: Bool {
        return copiedState.with { $0 }
    }

    var copiedSignal: Signal<Bool, NoError> {
        return copiedPromise.get()
    }

    var revealed: Bool {
        return revealedState.with { $0 }
    }

    func reveal() {
        _ = revealedState.swap(true)
    }

    func copy() {
        let pasteboard = self.pasteboard
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, concealed], owner: nil)
        pasteboard.setString(password, forType: .string)
        pasteboard.setString(password, forType: concealed)
        _ = copiedState.swap(true)
        copiedPromise.set(true)
    }
}

private let _id_export_password = InputDataIdentifier("_id_export_password")
private let _id_export_open_browser = InputDataIdentifier("_id_export_open_browser")
private let _id_export_reveal = InputDataIdentifier("_id_export_reveal")

private final class ExportPasswordRowItem: GeneralRowItem {
    fileprivate let textLayout: TextViewLayout
    fileprivate let copy: () -> Void
    fileprivate static let copySize: CGFloat = 30

    init(_ initialSize: NSSize, stableId: AnyHashable, password: String, revealed: Bool, reveal: @escaping () -> Void, copy: @escaping () -> Void, viewType: GeneralViewType) {
        let attributed = NSMutableAttributedString(string: password, attributes: [
            .font: NSFont.code(18),
            .foregroundColor: theme.colors.text,
            .kern: 1.5
        ])
        attributed.addAttribute(TextInputAttributes.spoiler, value: true as NSNumber, range: NSRange(location: 0, length: attributed.length))
        self.textLayout = TextViewLayout(attributed, maximumNumberOfLines: 1, alignment: .left, spoilerColor: theme.colors.text, isSpoilerRevealed: revealed, onSpoilerReveal: reveal)
        self.copy = copy
        super.init(initialSize, height: 50, stableId: stableId, viewType: viewType)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        textLayout.measure(width: blockWidth - viewType.innerInset.left - viewType.innerInset.right - ExportPasswordRowItem.copySize - 10)
        return result
    }

    override func viewClass() -> AnyClass {
        return ExportPasswordRowView.self
    }

    override var accessibilityLabel: String? {
        return strings().encryptedExportExportPassword
    }

    override var accessibilityValue: String? {
        return textLayout.attributedString.string
    }
}

private final class ExportPasswordRowView: GeneralContainableRowView {
    private let textView = TextView()
    private let copyButton = ImageButton()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(textView)
        addSubview(copyButton)
        textView.isSelectable = true
        textView.userInteractionEnabled = true
        copyButton.autohighlight = false
        copyButton.scaleOnClick = true
        copyButton.set(handler: { [weak self] _ in
            (self?.item as? ExportPasswordRowItem)?.copy()
        }, for: .Click)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? ExportPasswordRowItem else {
            return
        }
        textView.update(item.textLayout)
        copyButton.set(image: theme.icons.fast_copy_link, for: .Normal)
        copyButton.setFrameSize(NSMakeSize(ExportPasswordRowItem.copySize, ExportPasswordRowItem.copySize))
        copyButton.setAccessibilityLabel(strings().encryptedExportCopyPassword)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let item = item as? ExportPasswordRowItem else {
            return
        }
        let inset = item.viewType.innerInset
        textView.centerY(x: inset.left)
        copyButton.centerY(x: containerView.frame.width - inset.right - copyButton.frame.width + 6)
    }
}

func appendExportPasswordSection(_ entries: inout [InputDataEntry], sectionId: inout Int32, index: inout Int32, box: ExportPasswordBox, status: String, copy: @escaping () -> Void) {
    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().encryptedExportPasswordForThisExport), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
    index += 1

    let password = box.password
    let revealed = box.revealed
    entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_export_password, equatable: InputDataEquatable([password, revealed ? "revealed" : "hidden"]), comparable: nil, item: { initialSize, stableId in
        return ExportPasswordRowItem(initialSize, stableId: stableId, password: password, revealed: revealed, reveal: {
            box.reveal()
        }, copy: copy, viewType: .singleItem)
    }))
    index += 1

    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(status), data: .init(color: theme.colors.text, viewType: .textBottomItem)))
    index += 1

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1
}

func exportPasswordProgressStatus() -> String {
    return strings().encryptedExportSavePasswordAdvice
}

func copyExportPassword(_ box: ExportPasswordBox, window: Window) {
    box.copy()
    showModalText(for: window, text: strings().encryptedExportPasswordCopiedToClipboard)
}

private func exportReadyEntries(box: ExportPasswordBox, copied: Bool, copy: @escaping () -> Void, openInBrowser: @escaping () -> Void, reveal: @escaping () -> Void) -> [InputDataEntry] {
    var entries: [InputDataEntry] = []
    var sectionId: Int32 = 0
    var index: Int32 = 0

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    let passwordStatus = copied
        ? strings().encryptedExportPasswordCopiedAdvice
        : strings().encryptedExportSavePasswordReminder
    appendExportPasswordSection(&entries, sectionId: &sectionId, index: &index, box: box, status: passwordStatus, copy: copy)

    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_export_open_browser, data: .init(name: strings().encryptedExportOpenInBrowser, color: theme.colors.accent, type: .none, viewType: .firstItem, action: openInBrowser)))
    index += 1

    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_export_reveal, data: .init(name: strings().encryptedExportShowInFinder, color: theme.colors.accent, type: .none, viewType: .lastItem, action: reveal)))
    index += 1

    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().encryptedExportBrowserInstructions(EncryptedWebExport.viewerFileName, EncryptedWebExport.dataFolderName)), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
    index += 1

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    return entries
}

func openInDefaultBrowser(_ url: URL) {
    let workspace = NSWorkspace.shared
    guard let probe = URL(string: "https://telegram.org"), let browser = workspace.urlForApplication(toOpen: probe) else {
        workspace.open(url)
        return
    }
    if #available(macOS 10.15, *) {
        workspace.open([url], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    } else {
        _ = try? workspace.open([url], withApplicationAt: browser, options: [], configuration: [:])
    }
}

func EncryptedExportReadyController(window: Window, box: ExportPasswordBox, folderURL: URL) -> InputDataModalController {
    return encryptedExportReady(window: window, box: box, folderURL: folderURL).controller
}

func encryptedExportReady(window: Window, box: ExportPasswordBox, folderURL: URL) -> (controller: InputDataModalController, done: () -> Void) {
    var closeImpl: (() -> Void)?
    let viewerURL = folderURL.appendingPathComponent(EncryptedWebExport.viewerFileName)

    let copy: () -> Void = {
        copyExportPassword(box, window: window)
    }
    let openInBrowser: () -> Void = {
        openInDefaultBrowser(viewerURL)
    }
    let reveal: () -> Void = {
        NSWorkspace.shared.activateFileViewerSelecting([viewerURL])
    }

    let signal = box.copiedSignal |> deliverOnPrepareQueue |> map { copied in
        return InputDataSignalValue(entries: exportReadyEntries(box: box, copied: copied, copy: copy, openInBrowser: openInBrowser, reveal: reveal))
    }

    let controller = InputDataController(dataSignal: signal, title: strings().encryptedExportExportReady, hasDone: false)

    let done: () -> Void = {
        if box.copied {
            closeImpl?()
            return
        }
        verifyAlert(for: window, header: strings().encryptedExportSaveThePassword, information: strings().encryptedExportUncopiedPasswordWarning, ok: strings().encryptedExportCopyPassword, option: strings().encryptedExportCloseAnyway, optionIsSelected: nil, successHandler: { result in
            if case .basic = result {
                copy()
            }
            closeImpl?()
        })
    }

    let modalInteractions = ModalInteractions(acceptTitle: strings().encryptedExportDone, accept: {
        done()
    }, singleButton: true)

    let modalController = InputDataModalController(controller, modalInteractions: modalInteractions)
    modalController.closableImpl = {
        return false
    }

    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: {
        done()
    })

    closeImpl = { [weak modalController] in
        modalController?.close()
    }

    return (modalController, done)
}

func showEncryptedExportReady(window: Window, box: ExportPasswordBox, folderURL: URL) {
    showModal(with: EncryptedExportReadyController(window: window, box: box, folderURL: folderURL), for: window)
}
