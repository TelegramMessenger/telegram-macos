import Cocoa
import CoreMedia
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramMedia
import TGUIKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import TelegramMediaResources
import InAppSettings
import Localization
import ColorPalette
import MessageUtils
import FoundationUtils
import InlineMediaGrid


public class ChatMediaContentView: Control, NSDraggingSource, NSPasteboardItemDataProvider {

    
    
    
    private var acceptDragging:Bool = false
    private var inDragging:Bool = false
    private var requestingDragApproval = false
    public var isDraggingMedia: Bool { inDragging || requestingDragApproval }
    private var approvedDragResource: (id: String, expires: TimeInterval)?
    private var mouseDownPoint: NSPoint = NSZeroPoint
    public var parent:Message?
    public var media:Media?
    public var context:(any AccountContextProtocol)?
    public var parameters:ChatMediaLayoutParameters?
    public private(set) var fetchControls:FetchControls!
    public var fetchStatus: MediaResourceStatus? {
        didSet {
            let owner = self.fetchStatusOwnerKey
            self.statusChangeIsAnimatable = oldValue != nil && self.fetchStatusOwner == owner && mediaStatusKind(oldValue) != mediaStatusKind(self.fetchStatus)
            self.fetchStatusOwner = owner
        }
    }
    private var fetchStatusOwner: AnyHashable?
    public private(set) var statusChangeIsAnimatable: Bool = false
    public var hasFetchStatusForCurrentMedia: Bool {
        return self.fetchStatus != nil && self.fetchStatusOwner == self.fetchStatusOwnerKey
    }
    private var fetchStatusOwnerKey: AnyHashable? {
        if let parent = self.parent {
            return AnyHashable(parent.stableId)
        }
        return self.media?.id.map { AnyHashable($0) }
    }
    public var dragDisposable:MetaDisposable = MetaDisposable()
    public var positionFlags: LayoutPositionFlags?
    
    public override var accessibilityDefaultLabel: String? {
        switch media {
        case is TelegramMediaImage:
            return L.voiceOver.commonPhoto
        case let file as TelegramMediaFile:
            if file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
                return L.voiceOver.commonSticker
            }
            if file.isInstantVideo || file.isVideo && !file.isAnimated {
                return L.voiceOver.commonVideo
            }
            if file.isAnimated {
                return L.chat.listGIF
            }
            if file.isVoice {
                return L.voiceOver.commonVoiceMessage
            }
            if file.isMusic {
                return L.voiceOver.commonMusic
            }
            return L.voiceOver.commonFile
        case is TelegramMediaMap:
            return L.voiceOver.commonLocation
        default:
            return nil
        }
    }

    public override var backgroundColor: NSColor {
        get {
            return super.backgroundColor
        }
        set {
            super.backgroundColor = newValue
            for view in subviews {
                if !(view is TransformImageView) && !(view is SelectingControl) && !(view is GIFPlayerView) && !(view is ChatMessageAccessoryView) && !(view is ChatMediaEditControl) && !(view is ProgressIndicator) && !(view is VoiceTranscriptionControl) {
                    if let view = view as? View, view.isDynamicColorUpdateLocked {
                        continue
                    }
                    view.background = newValue
                }
            }
        }
    }
    
    weak var loomHistory: ChatLoomHistoryModel?

    var mediaHistory: ChatHistoryViewport? {
        loomHistory ?? enclosingChatHistoryModel
    }

    var mediaHistorySource: (ModalPreviewProtocol & InteractionContentViewProtocol)? {
        loomHistory ?? enclosingChatHistoryModel
    }

    var mediaScrollObservables: (content: NSView?, document: NSView?) {
        if let history = loomHistory ?? enclosingChatHistoryModel {
            return (history.clipObservable, history.documentObservable)
        }
        let scrollView = enclosingScrollView
        return (scrollView?.contentView, scrollView?.documentView)
    }
    
    
    public override init() {
        super.init()
        fetchControls = FetchControls(fetch: { [weak self] in
            self?.executeInteraction(true)
            self?.open()
        })
    }
    
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        fetchControls = FetchControls(fetch: { [weak self] in
            self?.executeInteraction(true)
        })
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public func playIfNeeded(_ playSound: Bool = false) {
        
    }
    
    public func willRemove() -> Void {
        //self.cancel()
    }
    
    public func clean() -> Void {
        
    }
    
    public func cancel() -> Void {
        
    }
    
    public func delete() -> Void {
        cancel()
        let engine = context?.engine.messages
        if let parentId = parent?.id {
            _ = context?.account.postbox.transaction({ transaction -> Void in
                engine?.deleteMessages(transaction: transaction, ids: [parentId])
            }).start()
        }
    }
    
    public override var allowsVibrancy: Bool {
        return true
    }
    
    public func cancelFetching() {
        if let context = context, let media = media {
            if let parent = parent, let parameters = parameters {
                parameters.cancelOperation(parent, media)
            } else {
                if let media = media as? TelegramMediaFile {
                    cancelFreeMediaFileInteractiveFetch(context: context, resource: media.resource)
                } else if let media = media as? TelegramMediaImage {
                    chatMessagePhotoCancelInteractiveFetch(account: context.account, photo: media)
                }
            }
        }
    }
    
    func reportMediaOpen() {
        if let parent, let media, let kind = EngineFeedMediaKind(media: media) {
            self.parameters?.feedInteraction?.reportFeedEvent?(parent.id, .openMedia(kind))
        }
    }

    public func open() -> Void {
        
    }
    
    public func fetch(userInitiated: Bool) -> Void {
        
    }
    
    public func preloadStreamblePart() {
        
    }
    
    public func updateMouse() {
        
    }
    
    public func executeInteraction(_ isControl:Bool) -> Void {
        if let fetchStatus = self.fetchStatus, userInteractionEnabled {
            switch fetchStatus {
            case .Fetching, .Paused:
                if isControl {
                    if let parent = parent, parent.flags.contains(.Unsent) && !parent.flags.contains(.Failed) {
                        delete()
                    }
                    cancelFetching()
                } else {
                }
            case .Remote:
                fetch(userInitiated: true)
            case .Local:
                open()
                break
            }
        }
    }
    
    public func previewMediaIfPossible() -> Bool {
        return false
    }
    
    deinit {
        self.clean()
        dragDisposable.dispose()
    }
     
     public func update(size: NSSize) {
         
     }
    
    func update(with media: Media, size: NSSize, context: any AccountContextProtocol, parent: Message? = nil,
                loomHistory: ChatLoomHistoryModel?, parameters: ChatMediaLayoutParameters? = nil, animated: Bool = false,
                positionFlags: LayoutPositionFlags? = nil, approximateSynchronousValue: Bool = false) {
        self.loomHistory = loomHistory
        update(with: media, size: size, context: context, parent: parent, parameters: parameters,
               animated: animated, positionFlags: positionFlags, approximateSynchronousValue: approximateSynchronousValue)
    }

    public func update(with media: Media, size:NSSize, context:any AccountContextProtocol, parent:Message?, parameters:ChatMediaLayoutParameters? = nil, animated: Bool = false, positionFlags: LayoutPositionFlags? = nil, approximateSynchronousValue: Bool = false) -> Void  {
        self.setContent(size: size, animated: animated)
        self.parameters = parameters
        self.positionFlags = positionFlags
        self.context = context
        self.parent = parent
                
        self.media = media
        
        if LockdownContentPolicy.restrictsAutomaticMedia {
            if autoDownload {
                fetch(userInitiated: false)
            }
            return
        }

        if let parameters = parameters {
            if let parent = parent {
                if parameters.automaticDownloadFunc(parent) {
                    fetch(userInitiated: false)
                    preloadStreamblePart()
                } else {
                    if parameters.preload {
                        preloadStreamblePart()
                    }
                }
            } else if parameters.automaticDownload {
                fetch(userInitiated: false)
                preloadStreamblePart()
            } else if parameters.preload {
                preloadStreamblePart()
            }
            
        }
        
    }
    
    public var autoDownload: Bool {
        if LockdownContentPolicy.restrictsAutomaticMedia {
            guard let parent, media is TelegramMediaImage, LockdownContentPolicy.trusts(parent) else { return false }
            return parameters?.automaticDownloadFunc(parent) == true
        }
        if let parameters = parameters {
            if let parent = parent {
                if parameters.automaticDownloadFunc(parent) {
                   return true
                }
            } else if parameters.automaticDownload {
               return true
            }
        }
        return false
    }
    
    public func addSublayer(_ layer:CALayer) -> Void {
        self.layer?.addSublayer(layer)
    }
    
    public func setContent(size:NSSize, animated: Bool) -> Void {
        let frame = NSMakeRect(NSMinX(self.frame), NSMinY(self.frame), size.width, size.height)
        let transition: ContainedViewLayoutTransition
        if animated {
            transition = .animated(duration: 0.2, curve: .easeOut)
        } else {
            transition = .immediate
        }
        transition.updateFrame(view: self, frame: frame)
    }
    
    public override func copy() -> Any {
        let view = View()
        view.frame = self.frame
        return view
    }
    
    public func interactionContentView(for innerId: AnyHashable, animateIn: Bool ) -> NSView {
        return self
    }
    
    public func interactionControllerDidFinishAnimation(interactive: Bool) {
        
    }
    
    public func videoTimebase() -> CMTimebase? {
        return nil
    }
    public func applyTimebase(timebase: CMTimebase?) {
        
    }
    
    public func addAccesoryOnCopiedView(view: NSView) {

    }
    
    public func draggingAbility(_ event:NSEvent) -> Bool {
        if let superview = superview {
            return NSPointInRect(superview.convert(event.locationInWindow, from: nil), frame)
        }
        return false
    }
    
    public override func mouseDown(with event: NSEvent) {
        
        if event.modifierFlags.contains(.control) {
            super.mouseDown(with: event)
            return
        }
        
        if userInteractionEnabled {
            inDragging = false
            dragpath = nil
            mouseDownPoint = convert(event.locationInWindow, from: nil)
            acceptDragging = draggingAbility(event) && parent != nil && !parent!.containsSecretMedia && !parent!.isCopyProtected()
            
            if let parent = parent, parent.id.peerId.namespace == Namespaces.Peer.SecretChat {
                acceptDragging = false
            }
            if hasHandlers {
                super.mouseDown(with: event)
            }
        }
        
        if !acceptDragging {
            super.superview?.mouseDown(with: event)
        }
    }
    
    public func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        switch context {
        case .outsideApplication:
            return .copy
        case .withinApplication:
            return []
        @unknown default:
            return []
        }
    }
    private var dragpath:String? = nil
    
    public func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        if let file = media as? TelegramMediaFile, lockdownFileRule(file, scope: .extended) == .never {
            return
        }
        if let dragpath = dragpath {
            pasteboard?.clearContents()
            pasteboard?.declareTypes([.kFilenames, .string], owner: self)
            pasteboard?.setPropertyList([dragpath], forType: .kFilenames)
            pasteboard?.setString(dragpath, forType: .string)
        }
    }
    
    
    public override func layout() {
        super.layout()
        self.updateLayout(size: frame.size, transition: .immediate)
    }
    
    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        
    }
    
    
    public override func mouseDragged(with event: NSEvent) {
        if self.fetchStatus == .Local {
            if !inDragging && acceptDragging {
                let current = convert(event.locationInWindow, from: nil)
                guard abs(mouseDownPoint.x - current.x) > 10 || abs(mouseDownPoint.y - current.y) > 10 else {
                    return
                }
                
                if let context = context, let resource = mediaResource(from: media), let mimeType = mediaResourceMIMEType(from: media) {
                    if let file = media as? TelegramMediaFile, lockdownFileRule(file, scope: .extended) != .allow {
                        let resourceId = file.resource.id.stringRepresentation
                        let approved = approvedDragResource.map { $0.id == resourceId && $0.expires > Date().timeIntervalSinceReferenceDate } ?? false
                        if lockdownFileRule(file, scope: .extended) == .never || !approved {
                            guard !requestingDragApproval else { return }
                            requestingDragApproval = true
                            acceptDragging = false
                            inDragging = true
                            confirmLockdownFileExport(file, for: context.window) { [weak self] confirmed in
                                guard let self else { return }
                                self.requestingDragApproval = false
                                if confirmed, let current = self.media as? TelegramMediaFile, current.resource.id.stringRepresentation == resourceId, lockdownFileRule(current, scope: .extended) != .never {
                                    self.approvedDragResource = (resourceId, Date().timeIntervalSinceReferenceDate + 30)
                                    tooltip(for: self, text: L.chat.mediaDragAgainToExport)
                                }
                            }
                            return
                        }
                    }
                    approvedDragResource = nil
                    let result = context.account.postbox.mediaBox.resourceData(resource) |> mapToSignal { [weak media] resource -> Signal<String?, NoError> in
                        if resource.complete {
                            return resourceType( mimeType: mimeType) |> mapToSignal { [weak media] ext -> Signal<String?, NoError> in
                                if let file = media as? TelegramMediaFile {
                                    return .single(lockdownFileTemporaryCopy(file, path: resource.storagePath, fileName: mediaResourceName(from: media, ext: ext)))
                                }
                                return .single(MediaBoxContent.temporaryCopy(path: resource.storagePath, fileName: mediaResourceName(from: media, ext: ext)))
                            }
                        } else {
                            return .single(nil)
                        }
                        
                        } |> deliverOnMainQueue
                    
                    dragDisposable.set(result.start(next: { [weak self] path in
                        if let strongSelf = self, let path = path {
                            if let file = strongSelf.media as? TelegramMediaFile, lockdownFileRule(file, scope: .extended) == .never {
                                return
                            }
                            strongSelf.dragpath = path
                            if let cgImage = strongSelf.contents {
                                let image = NSImage(cgImage: cgImage as! CGImage, size: strongSelf.contentFrame.size)
                                
                                let writer = NSPasteboardItem()
                                
                                writer.setDataProvider(strongSelf, forTypes: [.kFileUrl])
                                let item = NSDraggingItem( pasteboardWriter: writer )
                                item.setDraggingFrame(strongSelf.contentFrame, contents: image)
                                strongSelf.beginDraggingSession(with: [item], event: event, source: strongSelf)
                                
                            }
                            strongSelf.inDragging = true
                        }
                    }))
                    
                } else {
                    super.mouseDragged(with: event)
                }
                
            } else {
                super.superview?.mouseDragged(with: event)
            }
            
        } else {
            super.mouseDragged(with: event)
        }
        
    }
    
    public var canSpamClicks: Bool {
        return false
    }
    
    public override func mouseUp(with event: NSEvent) {
            
        if event.modifierFlags.contains(.control) {
            super.mouseUp(with: event)
            return
        }
        
        if userInteractionEnabled, hasHandlers {
            super.mouseUp(with: event)
        }
        if !inDragging && draggingAbility(event) && mouseInside() && userInteractionEnabled, event.clickCount <= 1 || canSpamClicks {
            executeInteraction(false)
        } else {
            super.superview?.mouseUp(with: event)
        }
        dragpath = nil
        dragDisposable.set(nil)
        inDragging = false
        acceptDragging = false
    }
    
    public var contents: Any? {
        return nil
    }
    
    
    public var contentFrame: NSRect {
        return bounds
    }
    
}

private func mediaStatusKind(_ status: MediaResourceStatus?) -> Int {
    switch status {
    case .none:
        return -1
    case .Remote:
        return 0
    case .Fetching, .Paused:
        return 1
    case .Local:
        return 2
    }
}
