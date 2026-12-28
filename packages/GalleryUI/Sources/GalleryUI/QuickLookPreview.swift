import DocumentXPC
import FilePreviewRules
import HiddenChats
import InstantPageRendering
import InputDataUI
import LockdownDialogs
import LockdownMode
import SwiftSignalKit
import TelegramCore
import Postbox
import LoomUI; import LoomCore; import LoomSignalBridge; import PlatformServices
import Foundation
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramMedia
import ChatModeTypes


public final class QuickLookPreview {
    public static let current = QuickLookPreview()

    private weak var delegate:InteractionContentViewProtocol?
    private var context: (any AccountContextProtocol)!
    private var file: TelegramMediaFile!
    private var message: Message?
    private let disposable:MetaDisposable = MetaDisposable()
    private var documentRequest: DocumentCancellation?
    private var documentGeneration = UUID()
    private var generatedPreview: URL?
    private var protectedCopy: MediaBoxPlaintextLease?

    public func show(context: any AccountContextProtocol, with file: TelegramMediaFile, of message: Message?, _ delegate:InteractionContentViewProtocol? = nil) {
        if lockdownFileRule(file) == .never {
            explainLockdownFileBlock(for: context.window)
        } else if lockdownFileRule(file) == .ask {
            if canOpenRiskyFileInLockdown(file) {
                let name = file.fileName ?? L.quickLook.preview
                confirmLockdownFileAction(file, for: context.window, title: L.quickLook.previewOpenRiskyFileTitle, information: L.quickLook.previewOpenRiskyFileInfo(name), action: L.quickLook.previewOpenFile) { [weak self] confirmed in
                    if confirmed, lockdownFileRule(file) != .never {
                        self?.present(context: context, with: file, of: message, delegate)
                    }
                }
            } else {
                QuickLookPreview.refuseInLockdown(context: context, file: file, of: message)
            }
        } else if needsPreviewWarning(file), DocumentFilePreview.format(extension: (file.fileName ?? "").pathWithSingleSlashes.pathExtension, mimeType: file.mimeType) == nil {
            LoomAppUI.ask(L.chat.fileQuickLookMalf, for: context.window) { [weak self] answer in
                guard answer.ok else { return }
                self?.present(context: context, with: file, of: message, delegate)
            }
        } else {
            self.present(context: context, with: file, of: message, delegate)
        }
    }

    private static func copy(_ file: TelegramMediaFile, of message: Message?, context: any AccountContextProtocol) -> Signal<(String?, MediaBoxPlaintextLease?), NoError> {
        let postbox = context.account.postbox
        return context.engine.markingCopyProtected(message.map { [$0] } ?? []) |> mapToSignal { messages in
            guard messages.contains(where: { $0.containsSecretMedia || $0.isCopyProtected() }) else { return copyToDownloads(file, postbox: postbox) |> map { ($0, nil) } }
            return postbox.mediaBox.resourceData(file.resource) |> take(1) |> deliverOn(Queue()) |> map { data in
                let lease = data.complete ? downloadName(file).flatMap { data.lease(fileName: $0.fileName) } : nil
                return (lease?.path, lease)
            }
        }
    }

    private func present(context: any AccountContextProtocol, with file: TelegramMediaFile, of message: Message?, _ delegate:InteractionContentViewProtocol?) {
        resetDocumentPreview()
        self.context = context
        self.file = file
        self.message = message
        self.delegate = delegate
        self.protectedCopy = nil
        disposable.set((QuickLookPreview.copy(file, of: message, context: context) |> deliverOnMainQueue).start(next: { [weak self] path, protectedCopy in
            guard let self else { return }
            self.protectedCopy = protectedCopy
            guard let path else {
                QuickLookPreview.explainUnsaved(file, for: context.window)
                return
            }
            let allowRiskyExtension = lockdownFileRule(file) == .allow || !canOpenRiskyFileInLockdown(file)
            if let mismatch = fileContentMismatch(path: path, fileName: file.fileName, allowsExtension: { allowRiskyExtension && isRiskyFileExtension($0) }) {
                if LockdownMode.effectiveRule(for: .riskyFiles) != .allow {
                    QuickLookPreview.refuseInLockdown(context: context, file: file, of: message)
                } else {
                    LoomAppUI.ask(QuickLookPreview.mismatchText(mismatch, fileName: file.fileName), ok: L.alert.ok, for: context.window) { [weak self] answer in
                        guard answer.ok else { return }
                        self?.open(path)
                    }
                }
                return
            }
            self.open(path)
        }))
    }

    private func open(_ path: String) {
        guard let file else { return }
        if lockdownFileRule(file) == .never {
            explainLockdownFileBlock(for: context.window)
            return
        }
        let ext = path.nsstring.pathExtension
        if let format = DocumentFilePreview.format(extension: ext, mimeType: file.mimeType) {
            resetDocumentPreview()
            let generation = documentGeneration
            let unavailable = L.unscoped.unknownError
            documentRequest = DocumentFilePreview.prepareDocument(at: URL(fileURLWithPath: path), formatHint: format, allowPlainText: true, pdf: DocumentPreviewRenderer.pdf) { [weak self] document in
                let preview = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(document?.ext ?? "txt")
                guard (try? (document?.data ?? Data(unavailable.utf8)).write(to: preview, options: .atomic)) != nil else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.documentGeneration == generation, self.file != nil else {
                        try? FileManager.default.removeItem(at: preview)
                        return
                    }
                    self.documentRequest = nil
                    self.generatedPreview = preview
                    self.showPanel(preview, original: URL(fileURLWithPath: path))
                }
            }
            return
        }
        if protectedCopy == nil, ext == "pkpass" || !FastSettings.openInQuickLook(ext) {
            Platform.current.workspace.openFile(path)
            return
        }
        showPanel(URL(fileURLWithPath: path))
    }

    private func showPanel(_ url: URL, original: URL? = nil) {
        let generation = documentGeneration
        let preview = { [weak self] () -> PlatformFilePreview? in
            guard let self, self.documentGeneration == generation else { return nil }
            if lockdownFileRule(self.file) == .never {
                self.close()
                return nil
            }
            let anchor = { [weak delegate = self.delegate, stableId = self.message?.chatStableId] (animateIn: Bool) in
                stableId.flatMap { delegate?.contentInteractionAnchor(for: $0, animateIn: animateIn)?.resolve() }
            }
            return PlatformFilePreview(file: url, original: original, title: self.file.fileName ?? L.quickLook.preview,
                                       sourceFrame: { anchor(false)?.screenFrame ?? .zero },
                                       sourceImage: { anchor(true)?.transitionImage().map { PlatformImage($0) } },
                                       closed: { [weak self] in
                if self?.documentGeneration == generation { self?.close() }
            }, refused: self.protectedCopy == nil ? nil : { [weak self] in
                guard let self, self.documentGeneration == generation, let message = self.message else { return }
                showProtectedCopyAlert(message, for: self.context.window)
                self.close()
            }, opens: self.opensOutside(original ?? url))
        }
        if let previews = Platform.current.filePreviews {
            previews.show(preview)
        } else {
            preview()?.showInFolder(Platform.current.workspace)
        }
    }

    private func opensOutside(_ path: URL) -> Bool {
        guard let message, message.id.peerId.namespace != Namespaces.Peer.SecretChat,
              !HiddenChatsContext.context(for: context.account).current.hiddenPeerIds.contains(message.id.peerId) else { return false }
        return !needsPreviewWarning(file) && PlatformDownloadName.isDocument(file.fileName ?? "")
            && fileContentMismatch(path: path.path, fileName: file.fileName, allowsExtension: { _ in false }) == nil
    }

    private static func explainUnsaved(_ file: TelegramMediaFile, for window: PlatformWindow) {
        guard lockdownFileRule(file, scope: .extended) != .never else { return }
        LoomAppUI.toast(L.unscoped.unknownError, for: window)
    }

    static func refuseInLockdown(context: any AccountContextProtocol, file: TelegramMediaFile, of message: Message?) {
        guard LockdownMode.effectiveRule(for: .riskyFiles) != .never else {
            explainLockdownFileBlock(for: context.window)
            return
        }
        let name = file.fileName ?? L.quickLook.preview
        confirmLockdownCategory(for: context.window, category: .riskyFiles, title: L.quickLook.previewRiskyFileBlocked, information: L.quickLook.previewRiskyFileBlockedInfo(name), action: L.quickLook.previewShowInFinder, blockedInformation: L.lockdown.blockedRiskyFiles) { confirmed in
            if confirmed {
                _ = (copy(file, of: message, context: context) |> take(1) |> deliverOnMainQueue).startStandalone(next: { path, protectedCopy in
                    guard let path else { return explainUnsaved(file, for: context.window) }
                    if protectedCopy != nil, let message { return showProtectedCopyAlert(message, for: context.window) }
                    if LockdownMode.effectiveRule(for: .riskyFiles) != .never {
                        Platform.current.workspace.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    }
                })
            }
        }
    }

    static func mismatchText(_ kind: FileContentKind, fileName: String?) -> String {
        let name = fileName ?? L.quickLook.preview
        switch kind {
        case .executable:
            return L.quickLook.previewDisguisedProgramInfo(name)
        case .script:
            return L.quickLook.previewDisguisedScriptInfo(name)
        case .archive:
            return L.quickLook.previewDisguisedArchiveInfo(name)
        case .pdf:
            return L.quickLook.previewDisguisedPDFInfo(name)
        case .other:
            return L.chat.fileQuickLookMalf
        }
    }

    deinit {
        documentRequest?.cancel()
        if let generatedPreview { try? FileManager.default.removeItem(at: generatedPreview) }
        disposable.dispose()
    }

    public func hide() {
        close()
        Platform.current.filePreviews?.hide()
    }

    private func close() {
        resetDocumentPreview()
        self.context = nil
        self.file = nil
        self.message = nil
        self.disposable.set(nil)
        self.protectedCopy = nil
    }

    private func resetDocumentPreview() {
        documentGeneration = UUID()
        documentRequest?.cancel()
        documentRequest = nil
        if let generatedPreview { try? FileManager.default.removeItem(at: generatedPreview) }
        generatedPreview = nil
    }
    
}
