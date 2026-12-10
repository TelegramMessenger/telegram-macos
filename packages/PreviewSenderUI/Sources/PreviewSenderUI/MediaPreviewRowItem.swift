import Cocoa
import TelegramCore
import InAppSettings
import HostedRows
import TGUIKit
import SwiftSignalKit
import Postbox
import ChatHistoryModel
import TelegramTheme
import Localization
import TelegramContext
import TelegramUtils
import TelegramMediaResources
import TelegramMediaImages
import StickerPreview
import MediaSenderTypes
import LottiePlayer

class MediaPreviewRowItem: HostedRowItem {

    let media: Media
    fileprivate let context: any AccountContextProtocol
    private let _stableId = arc4random()
    fileprivate let parameters: (any PreviewSenderMediaParametersHost)?
    fileprivate let edit:()->Void
    fileprivate let paint:()->Void
    fileprivate let delete: (()->Void)?
    fileprivate let editedData: OpaqueEditedImageData?
    fileprivate let theme: TelegramPresentationTheme
    fileprivate let payAmount: Int64?
    fileprivate let renderingPreview: CGImage?
    private let maxSingleHeight: CGFloat?
    init(_ initialSize: NSSize, media: Media, context: any AccountContextProtocol, theme: TelegramPresentationTheme, editedData: OpaqueEditedImageData? = nil, isSpoiler: Bool, payAmount: Int64?, renderingPreview: CGImage? = nil, maxSingleHeight: CGFloat? = nil, edit:@escaping()->Void = {}, paint:@escaping()->Void = {}, delete: (()->Void)? = nil) {
        self.renderingPreview = renderingPreview
        self.maxSingleHeight = maxSingleHeight
        self.edit = edit
        self.paint = paint
        self.delete = delete
        self.media = media
        self.context = context
        self.theme = theme
        self.payAmount = payAmount
        self.editedData = editedData
        self.parameters = PreviewSenderChatHooks.shared.makeMediaParameters(media, context, theme, isSpoiler, payAmount)
        
        super.init(initialSize)
        _ = makeSize(initialSize.width, oldWidth: 0)
    }
    
    
    private var overSize: CGFloat? = nil
    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        parameters?.makeLabelsForWidth(width - (media.isInteractiveMedia ? 20 : 60))
        
        if let maxSingleHeight, maxSingleHeight > 0 {
            if contentSize.height > maxSingleHeight {
                overSize = maxSingleHeight - 12
            } else {
                overSize = nil
            }
        }
        
        return result
    }

    func makeStandaloneView() -> HostedRowView {
        return MediaPreviewRowView(frame: .zero)
    }
    
    override var stableId: AnyHashable {
        return _stableId
    }
    
    override var identifier: String {
        return PreviewSenderChatHooks.shared.mediaContentIdentifier(media)
    }
    
    override var height: CGFloat {
        return contentSize.height + 12
    }
    
    var contentSize: NSSize {
        let contentSize = layoutSize
        
        let width = self.width - (media.isInteractiveMedia ? 20 : 40)
        
        var height: CGFloat = overSize ?? contentSize.height
        if let media = media as? TelegramMediaFile {
            if media.isSticker || media.isAnimatedSticker {
                height = width
            }
        }
        return NSMakeSize(width, height)
    }
    
    override var layoutSize: NSSize {
        return PreviewSenderChatHooks.shared.mediaContentSize(media, initialSize.width - (media.isInteractiveMedia ? 20 : 80))
    }
    
    override func viewClass() -> AnyClass {
        return MediaPreviewRowView.self
    }

    override var accessibilityLabel: String? {
        return previewSenderAccessibilityLabel(for: media)
    }

    override var accessibilityCustomActions: [NSAccessibilityCustomAction]? {
        var actions: [NSAccessibilityCustomAction] = []
        if media is TelegramMediaImage {
            actions.append(NSAccessibilityCustomAction(name: L.voiceOver.commonEdit, handler: { [weak self] in
                self?.edit()
                return true
            }))
            actions.append(NSAccessibilityCustomAction(name: L.voiceOver.commonDraw, handler: { [weak self] in
                self?.paint()
                return true
            }))
        } else if canEditPreviewVideo(media) {
            actions.append(NSAccessibilityCustomAction(name: L.voiceOver.commonEdit, handler: { [weak self] in
                self?.edit()
                return true
            }))
        }
        if delete != nil {
            actions.append(NSAccessibilityCustomAction(name: L.voiceOver.commonDelete, handler: { [weak self] in
                self?.delete?()
                return true
            }))
        }
        return actions.isEmpty ? nil : actions
    }
}

fileprivate class MediaPreviewRowView : HostedRowView, ModalPreviewRowViewProtocol {
    
    func fileAtPoint(_ point: NSPoint) -> (QuickPreviewMedia, NSView?)? {
        return contentHost?.quickPreviewMedia(includeExtendedTypes: true)
    }
    
    var contentHost: (any PreviewSenderMediaContentViewHost)?
    let editControl: MediaPreviewEditControl = MediaPreviewEditControl()
    override var needsDisplay: Bool {
        get {
            return super.needsDisplay
        }
        set {
            super.needsDisplay = true
            contentHost?.setNeedsDisplay(true)
        }
    }
    
    override func forceClick(in location: NSPoint) {
        _ = contentHost?.previewMediaIfPossible()
    }

    override func showContextMenu(_ event: NSEvent) {
        nextResponder?.rightMouseDown(with: event)
    }
    
    override func updateMouse(animated: Bool) {
        guard window != nil else {
            editControl.isHidden = true
            return
        }
        editControl.isHidden = !mouseInside()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateMouse(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        updateMouse(animated: true)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateMouse(animated: true)
    }
    
    override func shakeView() {
        contentHost?.shake()
    }
    override var backdorColor: NSColor {
        return .clear
    }
    
    override func set(item:HostedRowItem, animated:Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? MediaPreviewRowItem else { return }
        
        if contentHost == nil || contentHost?.contentIdentifier != item.identifier {
            self.contentHost?.view.removeFromSuperview()
            let host = PreviewSenderChatHooks.shared.makeMediaContentView(item.media)
            self.contentHost = host
            if let view = host?.view {
                self.addSubview(view)
            }
            addSubview(editControl)
            updateMouse(animated: animated)
        }
        
        
        editControl.isVideo = canEditPreviewVideo(item.media)
        editControl.canEdit = item.media is TelegramMediaImage || editControl.isVideo
        editControl.isInteractiveMedia = item.media.isInteractiveMedia || item.media.probablySticker
        editControl.canDelete = item.delete != nil
        editControl.set(edit: { [weak item] in
            item?.edit()
        }, paint: { [weak item] in
            item?.paint()
        }, delete: { [weak item] in
            item?.delete?()
        }, editedData: item.editedData)
        
        self.contentHost?.update(with: item.media, size: item.contentSize, context: item.context, parameters: item.parameters, animated: animated, positionFlags: nil)
        if let contentView = contentHost?.view {
            updateMediaPreviewRendering(item.renderingPreview, in: contentView, animated: animated)
        }
    }
    
    override func layout() {
        super.layout()
        guard let contentView = contentHost?.view else {return}
        contentView.setFrameOrigin(12, 6)
        if editControl.isInteractiveMedia {
            editControl.setFrameOrigin(NSMakePoint(frame.width - editControl.frame.width - 20, frame.height - editControl.frame.height - 20))
        } else {
            editControl.centerY(x: frame.width - editControl.frame.width - 10)
        }
    }
    
    open override func interactionContentView(for innerId: AnyHashable, animateIn: Bool ) -> NSView {
        if let content = self.contentHost?.interactionContentView(for: innerId, animateIn: animateIn) {
            return content
        }
        return self
    }
    
    
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
    }
    
    override var backgroundColor: NSColor {
        didSet {
            contentHost?.setBackgroundColor(backdorColor)
        }
    }
    
    override func viewWillMove(toSuperview newSuperview: NSView?) {
        if newSuperview == nil {
            self.contentHost?.willRemove()
        }
    }
    
}

final class MediaPreviewRenderingView: View {
    private let imageView = ImageView()
    private let progressBackground = View(frame: NSMakeRect(0, 0, 48, 48))
    private let progress = ProgressIndicator(frame: NSMakeRect(0, 0, 28, 28))

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        imageView.contentGravity = .resizeAspectFill
        imageView.isAccessibilityDecorative = true
        addSubview(imageView)
        progressBackground.backgroundColor = NSColor.black.withAlphaComponent(0.5)
        progressBackground.layer?.cornerRadius = progressBackground.frame.height / 2
        progress.progressColor = .white
        progressBackground.addSubview(progress)
        addSubview(progressBackground)
        autoresizingMask = [.width, .height]
        layer?.masksToBounds = true
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(image: CGImage) {
        imageView.image = image
    }

    override func layout() {
        super.layout()
        imageView.frame = bounds
        progressBackground.center()
        progress.center()
    }
}

func updateMediaPreviewRendering(_ image: CGImage?, in view: NSView, animated: Bool) {
    let current = view.subviews.compactMap { $0 as? MediaPreviewRenderingView }.first
    if let image {
        let overlay = current ?? MediaPreviewRenderingView(frame: view.bounds)
        overlay.frame = view.bounds
        overlay.update(image: image)
        view.addSubview(overlay)
    } else if let current {
        performSubviewRemoval(current, animated: animated)
    }
}

func canEditPreviewVideo(_ media: Media) -> Bool {
    guard let file = media as? TelegramMediaFile, file.isVideo, !file.isInstantVideo else {
        return false
    }
    return file.resource is LocalFileVideoMediaResource
}

func previewSenderAccessibilityLabel(for media: Media) -> String {
    if media is TelegramMediaImage {
        return L.voiceOver.commonPhoto
    }
    if let file = media as? TelegramMediaFile {
        if file.isVideo {
            return L.voiceOver.commonVideo
        }
        if file.isVoice {
            return L.voiceOver.commonVoiceMessage
        }
        if file.isMusic {
            return file.fileName ?? L.voiceOver.commonMusic
        }
        if file.isSticker || file.isAnimatedSticker {
            return L.voiceOver.commonSticker
        }
        return file.fileName ?? L.voiceOver.commonFile
    }
    return L.voiceOver.commonFile
}
