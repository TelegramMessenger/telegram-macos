import ImageDecodeXPC
import Cocoa
import DocumentXPC
import SwiftSignalKit
import Postbox
import TelegramCore

import TGUIKit
import TelegramMediaResources
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import TelegramMediaUtils
import InAppSettings
import Localization
import ColorPalette
import MessageUtils
import FoundationUtils
import InstantPageRendering
import ArchiveUtils
import AlertsUI
import ChatModeTypes

public class ChatFileContentView: ChatMediaContentView {
    
    private var progressView:RadialProgressView?
    private var thumbProgress: RadialProgressView?
    private let thumbView:TransformImageView = TransformImageView()
    
    private var actionText:TextView = TextView()
    
    private var actionInteractions:TextViewInteractions = TextViewInteractions()
    
    private let statusDisposable = MetaDisposable()
    private let fetchDisposable = MetaDisposable()
    private let openFileDisposable = MetaDisposable()
    private var openFileGeneration: UInt64 = 0
    private let modelPathDisposable = MetaDisposable()
    private var modelPreview: ChatModelPreviewView?
    private var modelPreviewPath: String?
    private var modelPreviewLease: MediaBoxPlaintextLease? {
        didSet {
            if oldValue !== self.modelPreviewLease {
                oldValue?.release()
            }
        }
    }
    private var modelPreviewFileId: MediaId?
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func previewMediaIfPossible() -> Bool {
        guard let context = self.context, let window = self._window, let table = mediaHistorySource, media?.isGraphicFile == true, fetchStatus == .Local else {return false}
        if let file = media as? TelegramMediaFile, lockdownFileRule(file) != .allow {
            ChatMediaUIHooks.shared.showQuickLookPreview(context, file, parent?.chatStableId, table)
            return true
        }
        startModalPreviewHandle(table, window: window, context: context)
        return true
    }
    
    public required init(frame frameRect: NSRect) {
        super.init(frame:frameRect)
        actionText.isSelectable = false
        self.addSubview(actionText)
        self.thumbView.setFrameSize(70,70)
        addSubview(thumbView)
        
        actionInteractions.processURL = {[weak self] (link) in
            if let link = link as? String, link.hasSuffix("download") {
                self?.executeInteraction(false)
            } else if let link = link as? String, link.hasSuffix("finder") {
                if let context = self?.context, let file = self?.media as? TelegramMediaFile {
                    showInFinder(file, account: context.account)
                }
            } else if let link = link as? String, link.hasSuffix("save") {
                if let context = self?.context, let file = self?.media as? TelegramMediaFile, self?.saveActionFileId == file.fileId, (self?.parameters as? ChatFileLayoutParameters)?.isCopyProtected == false {
                    saveToDownloadFolder(file, messageId: self?.parent?.id, account: context.account, window: context.window)
                }
            }
        }
    }
    
    public override func accessibilityChildren() -> [Any]? {
        let children = super.accessibilityChildren() ?? []
        let text = NSAccessibility.unignoredChildren(from: [actionText])
        let rest = children.filter { child in !text.contains(where: { ($0 as AnyObject) === (child as AnyObject) }) }
        return rest + text
    }
    
    public override func mouseUp(with event: NSEvent) {
        if thumbView._mouseInside(), userInteractionEnabled, !isDraggingMedia {
            executeInteraction(false)
        } else {
            super.mouseUp(with: event)
        }
    }
    
    public override func fetch(userInitiated: Bool) {
        if let context = context, let media = media as? TelegramMediaFile {
            if let parent = parent {
                fetchDisposable.set(messageMediaFileInteractiveFetched(context: context, messageId: parent.id, messageReference: .init(parent), file: media, userInitiated: userInitiated).start())
            } else {
                fetchDisposable.set(freeMediaFileInteractiveFetched(context: context, fileReference: FileMediaReference.standalone(media: media)).start())
            }
        }
    }
    
    public override func open() {
        openFileGeneration &+= 1
        openFileDisposable.set(nil)
        if let context = context, let media = media as? TelegramMediaFile, let parent = parent  {
            self.reportMediaOpen()
            if lockdownFileRule(media) != .allow {
                ChatMediaUIHooks.shared.showQuickLookPreview(context, media, parent.chatStableId, mediaHistorySource)
                return
            }
            let ext = ((media.fileName ?? "") as NSString).pathExtension.lowercased()
            let documentFormat = DocumentFilePreview.format(extension: ext, mimeType: media.mimeType)
            if let documentFormat, documentFormat != "md", documentFormat != "markdown" {
                ChatMediaUIHooks.shared.showQuickLookPreview(context, media, parent.chatStableId, mediaHistorySource)
                return
            }
            if documentFormat == nil && (media.isGraphicFile || media.isVideoFile) {
                parameters?.showMedia(parent)
            } else {

                let isMarkdown = documentFormat == "md" || documentFormat == "markdown"
                if #available(macOS 12.0, *), isMarkdown {
                    let generation = openFileGeneration
                    openFileDisposable.set((markdownWebpage(context: context, file: FileMediaReference.message(message: MessageReference(parent), media: media)) |> deliverOnMainQueue).start(next: { [weak self] result in
                        guard let self, self.openFileGeneration == generation, self.parent?.id == parent.id, self.media?.id == media.id else { return }
                        if let (webPage, fileURL) = result {
                            ChatNavigationHooks.shared.openBrowserTab(context, .instantView(url: fileURL.absoluteString, webPage: webPage, anchor: nil))
                        } else {
                            self.shake()
                        }
                    }))
                    return
                }

                ChatMediaUIHooks.shared.showQuickLookPreview(context, media, parent.chatStableId, mediaHistorySource)
            }
        }
    }

    
    public override func cancelFetching() {
        if let context = context, let media = media as? TelegramMediaFile {
            if let parameters = parameters, let parent = parent {
                parameters.cancelOperation(parent, media)
            } else {
                cancelFreeMediaFileInteractiveFetch(context: context, resource: media.resource)
            }
        }
    }
    
    public override func draggingAbility(_ event:NSEvent) -> Bool {
        return NSPointInRect(convert(event.locationInWindow, from: nil), self.thumbView.frame)
    }
    
    deinit {
        openFileDisposable.dispose()
        fetchDisposable.dispose()
        modelPathDisposable.dispose()
    }

    private func updateModelPreview(file: TelegramMediaFile, context: any AccountContextProtocol, presentation: ChatMediaPresentation, parameters: ChatFileLayoutParameters?) {
        guard parameters?.hasModelPreview == true, let hooks = ChatModelPreviewHooks.shared else {
            modelPreview?.removeFromSuperview()
            modelPreview = nil
            modelPreviewPath = nil
            modelPreviewLease = nil
            modelPreviewFileId = nil
            modelPathDisposable.set(nil)
            return
        }
        let view: ChatModelPreviewView
        if let current = modelPreview {
            view = current
        } else {
            view = hooks.makeView()
            view.fetchHandler = { [weak self] in
                self?.executeInteraction(false)
            }
            view.fallbackHandler = { [weak self] in
                self?.open()
            }
            view.openHandler = { [weak self] in
                self?.openModelViewer()
            }
            addSubview(view)
            modelPreview = view
        }
        if modelPreviewFileId != file.fileId {
            modelPreviewFileId = file.fileId
            modelPreviewPath = nil
            modelPreviewLease = nil
        }
        let backgroundColor = presentation.grayText.withAlphaComponent(0.1)
        let foregroundColor = presentation.grayText
        let isDark = theme.colors.isDark
        view.update(path: modelPreviewPath, fileName: file.fileName, mimeType: file.mimeType, backgroundColor: backgroundColor, foregroundColor: foregroundColor, isDark: isDark)

        let leaseFileName = file.fileName ?? "model"
        let signal = context.account.postbox.mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1) |> deliverOn(Queue.concurrentDefaultQueue()) |> map { data -> MediaBoxPlaintextLease? in
            return data.lease(fileName: leaseFileName)
        } |> deliverOnMainQueue
        modelPathDisposable.set(signal.start(next: { [weak self, weak file] lease in
            guard let self = self, let file = file, self.modelPreviewFileId == file.fileId, let lease = lease else {
                lease?.release()
                return
            }
            self.modelPreviewLease = lease
            self.modelPreviewPath = lease.path
            self.modelPreview?.update(path: lease.path, fileName: file.fileName, mimeType: file.mimeType, backgroundColor: backgroundColor, foregroundColor: foregroundColor, isDark: isDark)
        }))
    }

    private func openModelViewer() {
        guard let context = context, let file = media as? TelegramMediaFile, let path = modelPreviewPath, let hooks = ChatModelPreviewHooks.shared else {
            return
        }
        let parameters = self.parameters as? ChatFileLayoutParameters
        let restricted = parameters?.isCopyProtected == true || parent?.containsSecretMedia == true || parent?.isCopyProtected() == true
        let account = context.account
        hooks.open(ChatModelPreviewOpenRequest(window: context.window, path: path, fileName: file.fileName, mimeType: file.mimeType, fileSize: file.elapsedSize, canOpenExternally: !restricted, showInFinder: restricted ? nil : {
            showInFinder(file, account: account)
        }, saveAs: restricted ? nil : {
            saveAs(file, account: account)
        }, morphSource: { [weak self] in
            return self?.modelPreview
        }))
    }

    private var fileRowTop: CGFloat {
        guard modelPreview != nil else {
            return 0
        }
        return max(0, frame.height - (isHasThumb ? 70 : 40))
    }
    
    private var saveActionFileId: MediaId?

    public func actionLayout(status:MediaResourceStatus, archiveStatus: ArchiveStatus?, needsManualSave: Bool, file:TelegramMediaFile, presentation: ChatMediaPresentation, paremeters: ChatFileLayoutParameters?) -> TextViewLayout? {
        let attr:NSMutableAttributedString = NSMutableAttributedString()
        if let archiveStatus = archiveStatus {
            switch archiveStatus {
            case let .progress(progress):
                switch status {
                case .Fetching:
                    if parent != nil {
                        _ = attr.append(string: progress == 0 ? L.message.statusArchivePreparing : L.message.statusArchiving1("\(Int(progress * 100))%"), color: presentation.grayText, font: .normal(.text))
                        let layout = TextViewLayout(attr, constrainedWidth:frame.width - leftInset, maximumNumberOfLines:1, alwaysStaticItems: true)
                        layout.measure()
                        return layout
                    } else {
                        _ = attr.append(string: L.message.statusArchived, color: presentation.grayText, font: .normal(.text))
                        let layout = TextViewLayout(attr, constrainedWidth:frame.width - leftInset, maximumNumberOfLines:1, alwaysStaticItems: true)
                        layout.measure()
                        return layout
                    }
                   
                default:
                    break
                }
            case .none, .waiting:
                _ = attr.append(string: L.message.statusArchivePreparing, color: presentation.grayText, font: .normal(.text))
                let layout = TextViewLayout(attr, constrainedWidth:frame.width - leftInset, maximumNumberOfLines:1, alwaysStaticItems: true)
                layout.measure()
                return layout
            case .done:
                if parent == nil {
                    _ = attr.append(string: L.message.statusArchived, color: presentation.grayText, font: .normal(.text))
                    let layout = TextViewLayout(attr, constrainedWidth:frame.width - leftInset, maximumNumberOfLines:1, alwaysStaticItems: true)
                    layout.measure()
                    return layout
                }
            case let .fail(error):
                if parent == nil {
                    let errorText: String
                    switch error {
                    case .sizeLimit:
                        errorText = L.message.statusArchiveFailedSizeLimit
                    default:
                        errorText = L.message.statusArchiveFailed
                    }
                    _ = attr.append(string: errorText, color: theme.colors.redUI, font: .normal(.text))
                    let layout = TextViewLayout(attr, constrainedWidth:frame.width - leftInset, maximumNumberOfLines:1, alwaysStaticItems: true)
                    layout.measure()
                    return layout
                }
            }
           
        }
        switch status {
        case let .Fetching(_, progress), let .Paused(progress):
            if let parent = parent, parent.flags.contains(.Unsent) && !parent.flags.contains(.Failed) {
                let _ = attr.append(string: L.messages.fileStateFetchingOut2("\(Int(progress * 100.0))%"), color: presentation.grayText, font: .normalMonospaced(.text))
            } else {
                let current = String.prettySized(with: Int(Float(file.elapsedSize) * progress), removeToken: false, forceDecimal: true)
                let size = "\(current) / \(String.prettySized(with: file.elapsedSize))"
                let _ = attr.append(string: size, color: presentation.grayText, font: .normalMonospaced(.text))
            }
            let layout = TextViewLayout(attr, constrainedWidth:frame.width - leftInset, maximumNumberOfLines:1, alwaysStaticItems: true)
            layout.measure()
            return layout
            
        case .Local:
            if let _ = archiveStatus {
                let size = L.message.statusArchived
                let _ = attr.append(string: size, color: presentation.grayText, font: .normal(.text))
                let layout = TextViewLayout(attr, constrainedWidth:frame.width - leftInset, maximumNumberOfLines:1, alwaysStaticItems: true)
                layout.measure()
                return layout
            }
            return needsManualSave ? paremeters?.saveLayout : paremeters?.finderLayout
        case .Remote:
            return paremeters?.downloadLayout
        }
    }
    
    public override func update(with media: Media, size:NSSize, context: any AccountContextProtocol, parent:Message?, parameters:ChatMediaLayoutParameters? = nil, animated: Bool, positionFlags: LayoutPositionFlags? = nil, approximateSynchronousValue: Bool = false) {
        if self.parent?.id != parent?.id || self.media?.id != media.id {
            openFileGeneration &+= 1
            openFileDisposable.set(nil)
        }
        
        let file:TelegramMediaFile = media as! TelegramMediaFile
        var semanticMedia = self.parent?.stableId == parent?.stableId
        
        
        if parent == nil {
            semanticMedia = file.id == self.media?.id
        }
        let presentation: ChatMediaPresentation = parameters?.presentation ?? .Empty
        
        super.update(with: media, size: size, context: context, parent:parent, parameters:parameters, animated: animated, positionFlags: positionFlags)
        
        updateModelPreview(file: file, context: context, presentation: presentation, parameters: parameters as? ChatFileLayoutParameters)
        
        var updatedStatusSignal: Signal<(MediaResourceStatus, ArchiveStatus?), NoError>?
        let parameters = parameters as? ChatFileLayoutParameters
        
        var archiveSignal:Signal<ArchiveStatus?, NoError> = .single(nil)
        if let resource = file.resource as? LocalFileArchiveMediaResource {
            archiveSignal = archiver.archive(.resource(resource)) |> map {Optional($0)}
        }
        if let parent = parent, parent.flags.contains(.Unsent) && !parent.flags.contains(.Failed) {
            updatedStatusSignal = combineLatest(chatMessageFileStatus(context: context, message: parent, file: file), context.account.pendingMessageManager.pendingMessageStatus(parent.id), archiveSignal)
                |> map { resourceStatus, pendingStatus, archiveStatus in
                    if let archiveStatus = archiveStatus {
                        switch archiveStatus {
                        case let .progress(progress):
                            return (.Fetching(isActive: true, progress: Float(progress)), archiveStatus)
                        default:
                            break
                        }
                    }
                    if let pendingStatus = pendingStatus.0 {
                        return (.Fetching(isActive: true, progress: pendingStatus.progress.progress), archiveStatus)
                    } else {
                        return (resourceStatus, archiveStatus)
                    }
                } |> deliverOnMainQueue
        } else {
            let signal: Signal<MediaResourceStatus, NoError>
            if let parent = parent {
                signal = chatMessageFileStatus(context: context, message: parent, file: file, approximateSynchronousValue: approximateSynchronousValue)
            } else {
                signal = context.account.postbox.mediaBox.resourceStatus(file.resource)
            }
            updatedStatusSignal = combineLatest(signal, archiveSignal) |> map { resourceStatus, archiveStatus in
                if let archiveStatus = archiveStatus {
                    switch archiveStatus {
                    case let .progress(progress):
                        return (.Fetching(isActive: true, progress: Float(progress)), archiveStatus)
                    default:
                        break
                    }
                }
                return (resourceStatus, archiveStatus)
                } |> deliverOnMainQueue
        }
        
        let stableId:Int64
        if let sId = parent?.stableId {
            stableId = Int64(sId)
        } else {
            stableId = file.id?.id ?? 0
        }
        
        if !file.previewRepresentations.isEmpty {
            
            let arguments = TransformImageArguments(corners: ImageCorners(radius: 8), imageSize: file.previewRepresentations[0].dimensions.size, boundingSize: NSMakeSize(70, 70), intrinsicInsets: NSEdgeInsets())
            thumbView.setSignal(signal: cachedMedia(messageId: stableId, arguments: arguments, scale: backingScaleFactor), clearInstantly: !semanticMedia)
            
            let reference = parent != nil ? FileMediaReference.message(message: MessageReference(parent!), media: file) : FileMediaReference.standalone(media: file)
            
            if !thumbView.isFullyLoaded {
                thumbView.setSignal(chatMessageImageFile(account: context.account, fileReference: reference, progressive: false, scale: backingScaleFactor, synchronousLoad: false), clearInstantly: false, animate: true, synchronousLoad: false, cacheImage: { result in
                    cacheMedia(result, messageId: stableId, arguments: arguments, scale: System.backingScale)
                })
            }
            
            
            
            thumbView.set(arguments: arguments)
        } else {
            thumbView.setSignal(signal: .single(TransformImageResult(nil, false)))
        }
        
        self.setNeedsDisplay()
        
        if let signal = updatedStatusSignal, let parent = parent, let parameters = parameters {
            updatedStatusSignal = combineLatest(signal, parameters.getUpdatingMediaProgress(parent.id)) |> map { value, updating in
                if let progress = updating {
                    return (.Fetching(isActive: true, progress: progress), value.1)
                } else {
                    return value
                }
            }
        }
                
        if let updatedStatusSignal = updatedStatusSignal {
            self.statusDisposable.set((combineLatest(updatedStatusSignal, fileNeedsManualSave(file, postbox: context.account.postbox)) |> deliverOnMainQueue).start(next: { [weak self, weak file] value, needsManualSave in
                guard let `self` = self, let file = file else { return }
                let (status, archiveStatus) = value
                self.fetchStatus = status

                let animateStatus = self.statusChangeIsAnimatable
                
                let layout = self.actionLayout(status: status, archiveStatus: archiveStatus, needsManualSave: needsManualSave, file: file, presentation: presentation, paremeters: parameters)
                self.saveActionFileId = layout != nil && layout === parameters?.saveLayout ? file.fileId : nil
                if !self.actionText.isEqual(to: layout) {
                    layout?.interactions = self.actionInteractions
                    self.actionText.update(layout)
                }
                self.actionText.accessibilityPrefix = file.fileName
                if case .Remote = status {
                    self.actionText.accessibilityExposesLinks = false
                } else {
                    self.actionText.accessibilityExposesLinks = true
                }
                
                var removeThumbProgress: Bool = false
                if case .Local = status {
                    removeThumbProgress = true
                }
                
                if !file.previewRepresentations.isEmpty {
                    self.progressView?.removeFromSuperview()
                    self.progressView = nil
                    if !removeThumbProgress {
                        if self.thumbProgress == nil {
                            let progressView = RadialProgressView(theme:RadialProgressTheme(backgroundColor: .blackTransparent, foregroundColor: .white, icon: playerPlayThumb))
                            progressView.frame = CGRect(origin: CGPoint(), size: CGSize(width: 40.0, height: 40.0))
                            self.thumbProgress = progressView
                            self.addSubview(progressView)
                            let f = self.thumbView.focus(progressView.frame.size)
                            self.thumbProgress?.setFrameOrigin(f.origin)
                            progressView.fetchControls = self.fetchControls
                        }
                        switch status {
                        case .Remote:
                            self.thumbProgress?.setState(.Remote, animated: animateStatus)
                        case let .Fetching(_, progress), let .Paused(progress):
                            let sentGrouped = parent?.groupingKey != nil && (parent!.flags.contains(.Sending) || parent!.flags.contains(.Unsent))
                            if progress == 1.0, sentGrouped {
                                self.thumbProgress?.setState(.Success, animated: animateStatus)
                            } else {
                                self.thumbProgress?.setState(.Fetching(progress: progress, force: false), animated: animateStatus)
                            }
                        default:
                            break
                        }
                    } else {
                        if let progressView = self.thumbProgress {
                            switch progressView.state {
                            case .Fetching:
                                progressView.state = .Fetching(progress:1.0, force: false)
                            default:
                                break
                            }
                            self.thumbProgress = nil
                            progressView.layer?.animateAlpha(from: 1, to: 0, duration: 0.25, timingFunction: .linear, removeOnCompletion: false, completion: { [weak progressView] completed in
                                if completed {
                                    progressView?.removeFromSuperview()
                                }
                            })
                            
                        }
                    }
                    
                } else {
                    self.thumbProgress?.removeFromSuperview()
                    self.thumbProgress = nil
                    
                    if self.progressView == nil {
                        let progressView = RadialProgressView()
                        progressView.setFrameOrigin(NSMakePoint(0, self.fileRowTop))
                        self.progressView = progressView
                        self.addSubview(progressView)
                    }
                }
                
                
                guard let progressView = self.progressView else {
                    return
                }
                
                progressView.fetchControls = self.fetchControls
                
                switch status {
                case let .Fetching(_, progress), let .Paused(progress):
                    var progress = progress
                    if let archiveStatus = archiveStatus {
                        switch archiveStatus {
                        case .progress:
                            if parent != nil {
                                progress = 0.1
                            }
                        default:
                            break
                        }
                    }
                    progress = max(progress, 0.1)
                    progressView.theme = RadialProgressTheme(backgroundColor: file.previewRepresentations.isEmpty ? presentation.activityBackground : theme.colors.blackTransparent, foregroundColor:  file.previewRepresentations.isEmpty ? presentation.activityForeground : .white, icon: nil, blendMode: presentation.blendingMode)
                    
                    let sentGrouped = parent?.groupingKey != nil && (parent!.flags.contains(.Sending) || parent!.flags.contains(.Unsent))
                    if progress == 1.0, sentGrouped {
                        progressView.setState(.Success, animated: animateStatus)
                    } else {
                        progressView.setState(archiveStatus != nil && self.parent == nil ? .Icon(image: presentation.fileThumb) : .Fetching(progress: progress, force: false), animated: animateStatus)
                    }
                case .Local:
                    progressView.theme = RadialProgressTheme(backgroundColor: file.previewRepresentations.isEmpty ? presentation.activityBackground : .clear, foregroundColor:  file.previewRepresentations.isEmpty ? presentation.activityForeground : .clear, icon: nil, blendMode: presentation.blendingMode)
                    progressView.setState(!file.previewRepresentations.isEmpty ? .None : .Icon(image: presentation.fileThumb), animated: animateStatus)
                case .Remote:
                    progressView.theme = RadialProgressTheme(backgroundColor: file.previewRepresentations.isEmpty ? presentation.activityBackground : theme.colors.blackTransparent, foregroundColor: file.previewRepresentations.isEmpty ? presentation.activityForeground : .white, icon: nil, blendMode: presentation.blendingMode)
                    progressView.setState(archiveStatus != nil && self.parent == nil ? .Icon(image: presentation.fileThumb) : .Remote, animated: animateStatus)
                }
                
                progressView.userInteractionEnabled = status != .Local
            }))
        }
        
        
    }
    
    public override func layout() {
        super.layout()
        let top = fileRowTop
        modelPreview?.frame = NSMakeRect(0, 0, frame.width, max(0, top - ChatFileLayoutParameters.modelPreviewSpacing))
        thumbView.setFrameOrigin(NSMakePoint(0, top))
        let center = top + floorToScreenPixels(backingScaleFactor, (frame.height - top) / 2)
        actionText.setFrameOrigin(leftInset, isHasThumb ? center + 2 : top + 20)
        if isHasThumb {
            if let thumbProgress = thumbProgress {
                let f = thumbView.focus(thumbProgress.frame.size)
                thumbProgress.setFrameOrigin(f.origin)
            }
        } else {
            progressView?.setFrameOrigin(NSMakePoint(0, top))
        }
        
    }
    
    public var leftInset:CGFloat {
        if isHasThumb {
            return 70.0 + 10.0;
        } else {
            return 40.0 + 10.0;
        }
    }
    
    public var isHasThumb: Bool {
        if let file = self.media as? TelegramMediaFile, !file.previewRepresentations.isEmpty {
            return true
        } else {
            return false
        }
    }
    
    public override func draw(_ layer: CALayer, in ctx: CGContext) {
        
        super.draw(layer, in: ctx)
        
        let parameters = self.parameters as? ChatFileLayoutParameters

        if let name = parameters?.name {
            let top = fileRowTop
            let center = top + floorToScreenPixels(backingScaleFactor, (frame.height - top) / 2)
            name.1.draw(NSMakeRect(leftInset, isHasThumb ? center - name.0.size.height - 2 : top + 1, name.0.size.width, name.0.size.height), in: ctx, backingScaleFactor: backingScaleFactor, backgroundColor: backgroundColor)
        }
    }
    
    public override func copy() -> Any {
        if let media = media as? TelegramMediaFile, !media.previewRepresentations.isEmpty {
            return thumbView.copy()
        }
        return progressView?.copy() ?? self
    }
    
    public override var contents: Any? {
        return (copy() as? NSView)?.layer?.contents
    }
    
    public override var contentFrame: NSRect {
        if let media = media as? TelegramMediaFile, !media.previewRepresentations.isEmpty {
            return thumbView.frame
        }
        return progressView?.frame ?? frame
    }
    
    public override func interactionContentView(for innerId: AnyHashable, animateIn: Bool ) -> NSView {
        if let media = media as? TelegramMediaFile, !media.previewRepresentations.isEmpty {
            return thumbView
        }
        return progressView ?? self
    }
    

    public override func cancel() {
        fetchDisposable.set(nil)
        statusDisposable.set(nil)
        modelPathDisposable.set(nil)
    }
    
    public override func clean() {
        statusDisposable.dispose()
        modelPathDisposable.dispose()
    }
    
}
