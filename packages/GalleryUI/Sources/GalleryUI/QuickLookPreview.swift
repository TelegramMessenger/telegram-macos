import Cocoa
import DocumentXPC
import SwiftSignalKit
import TelegramCore

import Postbox
import TGUIKit
import Quartz
import Foundation
import Localization
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramMediaUtils
import ChatModeTypes
import AlertsUI
import LockdownMode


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
    let ext = (fileName ?? "").lowercased().nsstring.pathExtension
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
        do {
            try? FileManager.default.linkItem(atPath: path, toPath: self.path )
        }
    }
    
    var previewItemURL: URL! {
        return URL(fileURLWithPath: path)
    }
    
    var previewItemTitle: String! {
        if let media = media as? TelegramMediaFile {
            return media.fileName ?? strings().quickLookPreview
        }
        return strings().quickLookPreview
    }
}

fileprivate var preview:QuickLookPreview = {

    return QuickLookPreview()
}()

public class QuickLookPreview : NSObject, QLPreviewPanelDelegate, QLPreviewPanelDataSource {
    
    private var panel:QLPreviewPanel!
   
    private weak var delegate:InteractionContentViewProtocol?
    
    private var item:QuickLookPreviewItem!
    private var context: (any AccountContextProtocol)!
    private var media:Media!
    private var ready:Promise<(String?,String?)> = Promise()
    private let disposable:MetaDisposable = MetaDisposable()
    private let resourceDisposable:MetaDisposable = MetaDisposable()
    private var documentRequest: DocumentCancellation?
    private var documentGeneration = UUID()
    private var generatedPreview: URL?
    
    private var stableId:ChatHistoryEntryId?
    private let previewLease = Atomic<MediaBoxPlaintextLease?>(value: nil)
    
    override init() {
        super.init()
    }
    
    public func show(context: any AccountContextProtocol, with media:Media, stableId:ChatHistoryEntryId?,  _ delegate:InteractionContentViewProtocol? = nil) {
        if let file = media as? TelegramMediaFile, lockdownFileRule(file) == .never {
            explainLockdownFileBlock(for: context.window)
        } else if let file = media as? TelegramMediaFile, lockdownFileRule(file) == .ask {
            if canOpenRiskyFileInLockdown(file) {
                let name = file.fileName ?? strings().quickLookPreview
                confirmLockdownFileAction(file, for: context.window, title: strings().quickLookPreviewOpenRiskyFileTitle, information: strings().quickLookPreviewOpenRiskyFileInfo(name), action: strings().quickLookPreviewOpenFile) { [weak self] confirmed in
                    if confirmed, lockdownFileRule(file) != .never {
                        self?.present(context: context, with: media, stableId: stableId, delegate)
                    }
                }
            } else {
                QuickLookPreview.refuseInLockdown(context: context, file: file)
            }
        } else if let file = media as? TelegramMediaFile, needsPreviewWarning(file), DocumentFilePreview.format(extension: ((file.fileName ?? "") as NSString).pathExtension, mimeType: file.mimeType) == nil {
            verifyAlert_button(for: context.window, information: strings().chatFileQuickLookMalf, successHandler: { [weak self] _ in
                self?.present(context: context, with: media, stableId: stableId, delegate)
            })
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
        
      
        
        var mimeType:String = "image/jpeg"
        var fileResource:TelegramMediaResource?
        var fileName:String? = nil
        var forceExtension: String? = nil
        
        let signal:Signal<(String?, String?), NoError>
        
        if let file = media as? TelegramMediaFile {
            fileResource = file.resource
            mimeType = file.mimeType
            fileName = file.fileName
            if let ext = fileName?.nsstring.pathExtension, !ext.isEmpty {
                forceExtension = ext
            }
            
            
            
            signal = copyToDownloads(file, postbox: context.account.postbox) |> map { path in
                if let path = path {
                    return (Optional(path.nsstring.deletingPathExtension), Optional(path.nsstring.pathExtension))
                } else {
                    return (nil, nil)
                }
            }
        } else if let image = media as? TelegramMediaImage {
            fileResource = largestImageRepresentation(image.representations)?.resource
            if let fileResource = fileResource {
                let previewLease = self.previewLease
                signal = combineLatest(context.account.postbox.mediaBox.resourceData(fileResource), resourceType(mimeType: mimeType))
                    |> mapToSignal({ (data) -> Signal<(String?,String?), NoError> in
                        let ext = forceExtension ?? data.1
                        guard data.0.complete, let ext, ext != "*" else {
                            return .single((nil, nil))
                        }
                        guard let lease = data.0.lease(fileName: "Image.\(ext)") else {
                            return .single((nil, nil))
                        }
                        previewLease.swap(lease)?.release()
                        return .single((lease.path.nsstring.deletingPathExtension, ext))
                    })  |> deliverOnMainQueue
            } else {
                signal = .complete()
            }
           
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
                    ext = fileName?.nsstring.pathExtension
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
                                verifyAlert_button(for: context.window, information: QuickLookPreview.mismatchText(mismatch, fileName: file.fileName), ok: strings().alertOK, successHandler: { [weak strongSelf] _ in
                                    strongSelf?.open(path: path, ext: ext)
                                })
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
        if let format = DocumentFilePreview.format(extension: ext, mimeType: (self.media as? TelegramMediaFile)?.mimeType) {
            resetDocumentPreview()
            let generation = documentGeneration
            let unavailable = strings().unknownError
            documentRequest = DocumentFilePreview.prepareDocument(at: URL(fileURLWithPath: path + "." + ext), formatHint: format) { [weak self] document in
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
            NSWorkspace.shared.openFile(item.path)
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
        let name = file.fileName ?? strings().quickLookPreview
        confirmLockdownCategory(for: context.window, category: .riskyFiles, title: strings().quickLookPreviewRiskyFileBlocked, information: strings().quickLookPreviewRiskyFileBlockedInfo(name), action: strings().quickLookPreviewShowInFinder, blockedInformation: "Risky files are blocked by your Lockdown Mode settings.") { confirmed in //TODOLANG
            if confirmed {
                _ = (copyToDownloads(file, postbox: context.account.postbox) |> take(1) |> deliverOnMainQueue).startStandalone(next: { path in
                    if let path, LockdownMode.effectiveRule(for: .riskyFiles) != .never {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    }
                })
            }
        }
    }

    static func mismatchText(_ kind: FileContentKind, fileName: String?) -> String {
        let name = fileName ?? strings().quickLookPreview
        switch kind {
        case .executable:
            return strings().quickLookPreviewDisguisedProgramInfo(name)
        case .script:
            return strings().quickLookPreviewDisguisedScriptInfo(name)
        case .archive:
            return strings().quickLookPreviewDisguisedArchiveInfo(name)
        case .pdf:
            return strings().quickLookPreviewDisguisedPDFInfo(name)
        case .other:
            return strings().chatFileQuickLookMalf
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
        documentRequest?.cancel()
        if let generatedPreview { try? FileManager.default.removeItem(at: generatedPreview) }
        disposable.dispose()
        resourceDisposable.dispose()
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
    
    public override class func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        var bp = 0
        bp += 1
    }
    
    public func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
        
        if let stableId = stableId {
            let view:NSView? = delegate?.contentInteractionView(for: stableId, animateIn: false)
            
            if let view = view, let window = view.window {
              //  let tframe = view.frame
                return  window.convertToScreen(view.convert(view.bounds, to: nil))
            }
        }
        
       return NSZeroRect
    }
    
    	
    
    public func previewPanel(_ panel: QLPreviewPanel!, transitionImageFor item: QLPreviewItem!, contentRect: UnsafeMutablePointer<NSRect>!) -> Any! {
        
        if let stableId = stableId {
            let view:NSView? = delegate?.contentInteractionView(for: stableId, animateIn: true)
            
            if let view = view?.copy() as? View, let contents = view.layer?.contents {
                return NSImage(cgImage: contents as! CGImage, size: view.frame.size)
            }
        }
        return nil //fake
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
        self.resourceDisposable.set(nil)
    }

    private func resetDocumentPreview() {
        documentGeneration = UUID()
        documentRequest?.cancel()
        documentRequest = nil
        if let generatedPreview { try? FileManager.default.removeItem(at: generatedPreview) }
        generatedPreview = nil
    }
    
}
