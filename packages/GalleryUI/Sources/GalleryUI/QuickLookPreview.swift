import DocumentXPC
import FilePreviewRules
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
    private var media:Media!
    private let disposable:MetaDisposable = MetaDisposable()
    private var documentRequest: DocumentCancellation?
    private var documentGeneration = UUID()
    private var generatedPreview: URL?
    
    private var stableId:ChatHistoryEntryId?
    private let previewLease = Atomic<MediaBoxPlaintextLease?>(value: nil)

    public func show(context: any AccountContextProtocol, with media:Media, stableId:ChatHistoryEntryId?,  _ delegate:InteractionContentViewProtocol? = nil) {
        if let file = media as? TelegramMediaFile, lockdownFileRule(file) == .never {
            explainLockdownFileBlock(for: context.window)
        } else if let file = media as? TelegramMediaFile, lockdownFileRule(file) == .ask {
            if canOpenRiskyFileInLockdown(file) {
                let name = file.fileName ?? L.quickLook.preview
                confirmLockdownFileAction(file, for: context.window, title: L.quickLook.previewOpenRiskyFileTitle, information: L.quickLook.previewOpenRiskyFileInfo(name), action: L.quickLook.previewOpenFile) { [weak self] confirmed in
                    if confirmed, lockdownFileRule(file) != .never {
                        self?.present(context: context, with: media, stableId: stableId, delegate)
                    }
                }
            } else {
                QuickLookPreview.refuseInLockdown(context: context, file: file)
            }
        } else if let file = media as? TelegramMediaFile, needsPreviewWarning(file), DocumentFilePreview.format(extension: (file.fileName ?? "").pathWithSingleSlashes.pathExtension, mimeType: file.mimeType) == nil {
            LoomAppUI.ask(L.chat.fileQuickLookMalf, for: context.window) { [weak self] answer in
                guard answer.ok else { return }
                self?.present(context: context, with: media, stableId: stableId, delegate)
            }
        } else {
            self.present(context: context, with: media, stableId: stableId, delegate)
        }
    }

    private func present(context: any AccountContextProtocol, with media:Media, stableId:ChatHistoryEntryId?,  _ delegate:InteractionContentViewProtocol?) {
        resetDocumentPreview()
        self.context = context
        self.media = media
        self.delegate = delegate
        self.stableId = stableId
        self.previewLease.swap(nil)?.release()
        let signal: Signal<String?, NoError>
        if let file = media as? TelegramMediaFile {
            signal = copyToDownloads(file, postbox: context.account.postbox)
        } else if let image = media as? TelegramMediaImage, let fileResource = largestImageRepresentation(image.representations)?.resource {
            let previewLease = self.previewLease
            signal = combineLatest(context.account.postbox.mediaBox.resourceData(fileResource), resourceType(mimeType: "image/jpeg"))
                |> mapToSignal({ (data) -> Signal<String?, NoError> in
                    guard data.0.complete, let ext = data.1, ext != "*", let lease = data.0.lease(fileName: "Image.\(ext)") else {
                        return .single(nil)
                    }
                    previewLease.swap(lease)?.release()
                    return .single(lease.path)
                })
        } else {
            signal = .complete()
        }
        disposable.set((signal |> deliverOnMainQueue).start(next: { [weak self] path in
            guard let self else { return }
            let file = self.media as? TelegramMediaFile
            guard let path else {
                if let file { QuickLookPreview.explainUnsaved(file, for: context.window) }
                return
            }
            if let file {
                if lockdownFileRule(file) == .never {
                    explainLockdownFileBlock(for: context.window)
                    return
                }
                let allowRiskyExtension = lockdownFileRule(file) == .allow || !canOpenRiskyFileInLockdown(file)
                if let mismatch = fileContentMismatch(path: path, fileName: file.fileName, allowsExtension: { allowRiskyExtension && isRiskyFileExtension($0) }) {
                    if LockdownMode.effectiveRule(for: .riskyFiles) != .allow {
                        QuickLookPreview.refuseInLockdown(context: context, file: file)
                    } else {
                        LoomAppUI.ask(QuickLookPreview.mismatchText(mismatch, fileName: file.fileName), ok: L.alert.ok, for: context.window) { [weak self] answer in
                            guard answer.ok else { return }
                            self?.open(path)
                        }
                    }
                    return
                }
            }
            self.open(path)
        }))
    }

    private func open(_ path: String) {
        if let file = self.media as? TelegramMediaFile, lockdownFileRule(file) == .never {
            explainLockdownFileBlock(for: context.window)
            return
        }
        let ext = path.nsstring.pathExtension
        if let format = DocumentFilePreview.format(extension: ext, mimeType: (self.media as? TelegramMediaFile)?.mimeType) {
            resetDocumentPreview()
            let generation = documentGeneration
            let unavailable = L.unscoped.unknownError
            documentRequest = DocumentFilePreview.prepareDocument(at: URL(fileURLWithPath: path), formatHint: format, allowPlainText: true, pdf: DocumentPreviewRenderer.pdf) { [weak self] document in
                let preview = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(document?.ext ?? "txt")
                guard (try? (document?.data ?? Data(unavailable.utf8)).write(to: preview, options: .atomic)) != nil else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.documentGeneration == generation, self.media != nil else {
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
        if ext == "pkpass" || !FastSettings.openInQuickLook(ext) {
            Platform.current.workspace.openFile(path)
            return
        }
        showPanel(URL(fileURLWithPath: path))
    }

    private func showPanel(_ url: URL, original: URL? = nil) {
        let generation = documentGeneration
        let preview = { [weak self] () -> PlatformFilePreview? in
            guard let self, self.documentGeneration == generation else { return nil }
            let file = self.media as? TelegramMediaFile
            if let file, lockdownFileRule(file) == .never {
                self.close()
                return nil
            }
            let anchor = { [weak delegate = self.delegate, stableId = self.stableId] (animateIn: Bool) in
                stableId.flatMap { delegate?.contentInteractionAnchor(for: $0, animateIn: animateIn)?.resolve() }
            }
            return PlatformFilePreview(file: url, original: original, title: file?.fileName ?? L.quickLook.preview,
                                       sourceFrame: { anchor(false)?.screenFrame ?? .zero },
                                       sourceImage: { anchor(true)?.transitionImage().map { PlatformImage($0) } },
                                       closed: { [weak self] in
                if self?.documentGeneration == generation { self?.close() }
            })
        }
        if let previews = Platform.current.filePreviews {
            previews.show(preview)
        } else if let preview = preview() {
            Platform.current.workspace.activateFileViewerSelecting([preview.original])
        }
    }

    private static func explainUnsaved(_ file: TelegramMediaFile, for window: PlatformWindow) {
        guard lockdownFileRule(file, scope: .extended) != .never else { return }
        LoomAppUI.toast(L.unscoped.unknownError, for: window)
    }

    static func refuseInLockdown(context: any AccountContextProtocol, file: TelegramMediaFile) {
        guard LockdownMode.effectiveRule(for: .riskyFiles) != .never else {
            explainLockdownFileBlock(for: context.window)
            return
        }
        let name = file.fileName ?? L.quickLook.preview
        confirmLockdownCategory(for: context.window, category: .riskyFiles, title: L.quickLook.previewRiskyFileBlocked, information: L.quickLook.previewRiskyFileBlockedInfo(name), action: L.quickLook.previewShowInFinder, blockedInformation: L.lockdown.blockedRiskyFiles) { confirmed in
            if confirmed {
                _ = (copyToDownloads(file, postbox: context.account.postbox) |> take(1) |> deliverOnMainQueue).startStandalone(next: { path in
                    guard let path else { return explainUnsaved(file, for: context.window) }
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
        previewLease.swap(nil)?.release()
    }

    public func hide() {
        close()
        Platform.current.filePreviews?.hide()
    }

    private func close() {
        resetDocumentPreview()
        self.context = nil
        self.media = nil
        self.stableId = nil
        self.disposable.set(nil)
        self.previewLease.swap(nil)?.release()
    }

    private func resetDocumentPreview() {
        documentGeneration = UUID()
        documentRequest?.cancel()
        documentRequest = nil
        if let generatedPreview { try? FileManager.default.removeItem(at: generatedPreview) }
        generatedPreview = nil
    }
    
}
