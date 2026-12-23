import InputDataUI
import LockdownDialogs
import LockdownMode
import SwiftSignalKit
import TelegramCore
import Postbox
import LoomUI; import PlatformServices
import Quartz
import Foundation
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramMedia
import ChatModeTypes


enum FileContentKind: Equatable {
    case executable
    case script
    case archive
    case pdf
    case other
}

func fileContentKind(at path: String) -> FileContentKind {
    guard let handle = FileHandle(forReadingAtPath: path) else {
        return .other
    }
    let head = [UInt8](handle.readData(ofLength: 8))
    handle.closeFile()
    guard head.count >= 4 else {
        return .other
    }
    let magic = UInt32(head[0]) << 24 | UInt32(head[1]) << 16 | UInt32(head[2]) << 8 | UInt32(head[3])
    switch magic {
    case 0xFEEDFACE, 0xFEEDFACF, 0xCEFAEDFE, 0xCFFAEDFE, 0xCAFEBABE, 0xBEBAFECA:
        return .executable
    case 0x504B0304, 0x52617221, 0x377ABCAF, 0x1F8B0800, 0x1F8B0808, 0x425A6839, 0xFD377A58:
        return .archive
    case 0x25504446:
        return .pdf
    default:
        break
    }
    if head[0] == 0x4D, head[1] == 0x5A {
        return .executable
    }
    if head[0] == 0x23, head[1] == 0x21 {
        return .script
    }
    return .other
}

private let zipContainerExtensions: Set<String> = ["docx", "xlsx", "pptx", "odt", "ods", "odp", "pages", "numbers", "key", "epub", "sketch", "kmz", "aar", "nupkg", "tgs", "usdz"]

func fileContentMismatch(path: String, fileName: String?, allowRiskyExtension: Bool = true) -> FileContentKind? {
    let ext = (fileName ?? "").lowercased().pathWithSingleSlashes.pathExtension
    let kind = fileContentKind(at: path)
    switch kind {
    case .other:
        return nil
    case .pdf:
        return ext == "pdf" || ext == "ai" ? nil : kind
    case .archive:
        return (allowRiskyExtension && isRiskyFileExtension(ext)) || zipContainerExtensions.contains(ext) ? nil : kind
    case .executable, .script:
        return (allowRiskyExtension && isRiskyFileExtension(ext)) ? nil : kind
    }
}

private class QuickLookPreviewItem : NSObject, QLPreviewItem {
    let media:Media
    let path:String
    init(with media:Media, path:String, ext:String = "txt") {
        self.path = path + "." + ext
        self.media = media
        try? FileManager.default.linkItem(atPath: path, toPath: self.path)
    }

    var previewItemURL: URL! {
        return URL(fileURLWithPath: path)
    }

    var previewItemTitle: String! {
        (media as? TelegramMediaFile)?.fileName ?? L.quickLook.preview
    }
}

private let preview = QuickLookPreview()

public class QuickLookPreview : NSObject, QLPreviewPanelDelegate, QLPreviewPanelDataSource {
    
    private var panel:QLPreviewPanel!
   
    private weak var delegate:InteractionContentViewProtocol?
    
    private var item:QuickLookPreviewItem!
    private var context: (any AccountContextProtocol)!
    private var media:Media!
    private var ready:Promise<(String?,String?)> = Promise()
    private let disposable:MetaDisposable = MetaDisposable()
    private var documentRequest: (() -> Void)?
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
        } else if let file = media as? TelegramMediaFile, needsPreviewWarning(file), GalleryHooks.shared.documentPreviewFormat((file.fileName ?? "").pathWithSingleSlashes.pathExtension, file.mimeType) == nil {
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
        panel = QLPreviewPanel.shared()
        let fileName = (media as? TelegramMediaFile)?.fileName
        let signal: Signal<(String?, String?), NoError>
        if let file = media as? TelegramMediaFile {
            signal = copyToDownloads(file, postbox: context.account.postbox) |> map { path in
                (path?.nsstring.deletingPathExtension, path?.nsstring.pathExtension)
            }
        } else if let image = media as? TelegramMediaImage, let fileResource = largestImageRepresentation(image.representations)?.resource {
            let previewLease = self.previewLease
            signal = combineLatest(context.account.postbox.mediaBox.resourceData(fileResource), resourceType(mimeType: "image/jpeg"))
                |> mapToSignal({ (data) -> Signal<(String?,String?), NoError> in
                    guard data.0.complete, let ext = data.1, ext != "*", let lease = data.0.lease(fileName: "Image.\(ext)") else {
                        return .single((nil, nil))
                    }
                    previewLease.swap(lease)?.release()
                    return .single((lease.path.nsstring.deletingPathExtension, ext))
                }) |> deliverOnMainQueue
        } else {
            signal = .complete()
        }
        self.ready.set(signal |> deliverOnMainQueue)
        disposable.set(ready.get().start(next: { [weak self] (path,ext) in
            if let strongSelf = self, let path = path {
                if let file = strongSelf.media as? TelegramMediaFile, lockdownFileRule(file) == .never {
                    explainLockdownFileBlock(for: context.window)
                    return
                }
                var ext:String? = ext
                if ext == nil || ext == "*" {
                    ext = fileName?.pathWithSingleSlashes.pathExtension
                }
                if let ext = ext {
                    if let file = strongSelf.media as? TelegramMediaFile {
                        let allowRiskyExtension = lockdownFileRule(file) == .allow || !canOpenRiskyFileInLockdown(file)
                        let mismatch = fileContentMismatch(path: path + "." + ext, fileName: file.fileName, allowRiskyExtension: allowRiskyExtension)
                            ?? fileContentMismatch(path: path, fileName: file.fileName, allowRiskyExtension: allowRiskyExtension)
                        if let mismatch {
                            if LockdownMode.effectiveRule(for: .riskyFiles) != .allow {
                                QuickLookPreview.refuseInLockdown(context: context, file: file)
                            } else {
                                LoomAppUI.ask(QuickLookPreview.mismatchText(mismatch, fileName: file.fileName), ok: L.alert.ok, for: context.window) { [weak strongSelf] answer in
                                    guard answer.ok else { return }
                                    strongSelf?.open(path: path, ext: ext)
                                }
                            }
                            return
                        }
                    }
                    strongSelf.open(path: path, ext: ext)
                }
            }
        }))
    }

    private func open(path: String, ext: String) {
        if let file = self.media as? TelegramMediaFile, lockdownFileRule(file) == .never {
            explainLockdownFileBlock(for: context.window)
            return
        }
        if let format = GalleryHooks.shared.documentPreviewFormat(ext, (self.media as? TelegramMediaFile)?.mimeType) {
            resetDocumentPreview()
            let generation = documentGeneration
            let unavailable = L.unscoped.unknownError
            documentRequest = GalleryHooks.shared.prepareDocumentPreview(URL(fileURLWithPath: path + "." + ext), format) { [weak self] document in
                let preview = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(document?.ext ?? "txt")
                guard (try? (document?.data ?? Data(unavailable.utf8)).write(to: preview, options: .atomic)) != nil else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.documentGeneration == generation, self.media != nil else {
                        try? FileManager.default.removeItem(at: preview)
                        return
                    }
                    self.documentRequest = nil
                    self.generatedPreview = preview
                    self.item = QuickLookPreviewItem(with: self.media, path: preview.deletingPathExtension().path, ext: preview.pathExtension)
                    self.openPanelInRunLoop()
                }
            }
            return
        }
        let item = QuickLookPreviewItem(with: self.media, path:path, ext:ext)
        if ext == "pkpass" || !FastSettings.openInQuickLook(ext) {
            Platform.current.workspace.openFile(item.path)
            return
        }
        self.item = item
        RunLoop.current.add(Timer.scheduledTimer(timeInterval: 0, target: self, selector: #selector(self.openPanelInRunLoop), userInfo: nil, repeats: false), forMode: RunLoop.Mode.modalPanel)
    }

    static func refuseInLockdown(context: any AccountContextProtocol, file: TelegramMediaFile) {
        guard LockdownMode.effectiveRule(for: .riskyFiles) != .never else {
            explainLockdownFileBlock(for: context.window)
            return
        }
        let name = file.fileName ?? L.quickLook.preview
        confirmLockdownCategory(for: context.window, category: .riskyFiles, title: L.quickLook.previewRiskyFileBlocked, information: L.quickLook.previewRiskyFileBlockedInfo(name), action: L.quickLook.previewShowInFinder, blockedInformation: L.lockdown.blockedRiskyFiles, useLoomCaption: true) { confirmed in
            if confirmed {
                _ = (copyToDownloads(file, postbox: context.account.postbox) |> take(1) |> deliverOnMainQueue).startStandalone(next: { path in
                    if let path, LockdownMode.effectiveRule(for: .riskyFiles) != .never {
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

    
    
    @objc func openPanelInRunLoop() {
        if let file = self.media as? TelegramMediaFile, lockdownFileRule(file) == .never {
            return
        }
        
        panel.updateController()
        if !isOpened() {
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.currentPreviewItemIndex = 0
        }

    }
    
    
    func isOpened() -> Bool {
        return QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
    }
    
    public static var current:QuickLookPreview! {
        return preview
    }
    
    deinit {
        documentRequest?()
        if let generatedPreview { try? FileManager.default.removeItem(at: generatedPreview) }
        disposable.dispose()
        previewLease.swap(nil)?.release()
    }

    public func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        return item
    }
    
    public func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        return 1
    }
    
    public func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        return true
    }
    
    public func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
        guard let stableId else { return .zero }
        return delegate?.contentInteractionAnchor(for: stableId, animateIn: false)?.resolve()?.screenFrame ?? .zero
    }

    public func previewPanel(_ panel: QLPreviewPanel!, transitionImageFor item: QLPreviewItem!, contentRect: UnsafeMutablePointer<NSRect>!) -> Any! {
        guard let stableId else { return nil }
        return delegate?.contentInteractionAnchor(for: stableId, animateIn: true)?.resolve()?.transitionImage()?.nsImage
    }

    public func hide() -> Void {
        resetDocumentPreview()
        if isOpened() {
            panel.orderOut(nil)
        }
        self.context = nil
        self.media = nil
        self.stableId = nil
        self.disposable.set(nil)
    }

    private func resetDocumentPreview() {
        documentGeneration = UUID()
        documentRequest?()
        documentRequest = nil
        if let generatedPreview { try? FileManager.default.removeItem(at: generatedPreview) }
        generatedPreview = nil
    }
    
}
