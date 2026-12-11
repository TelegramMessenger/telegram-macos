import Cocoa
import SwiftSignalKit
import Postbox
import TelegramCore
import TGUIKit
import TelegramContext
import InlineStickers
import TelegramUtils
import TelegramMediaResources
import InlineStickerLayer

public final class PaidContentView: NSVisualEffectView {
    private static let starCurrencyFile: TelegramMediaFile = {
        let resource = LocalBundleResource(name: "star_currency_new", ext: "tgs")
        return TelegramMediaFile(fileId: MediaId(namespace: 0, id: MediaId.Id(resource.name.hashValue)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), .Animated, .FileName(fileName: "telegram-animoji.tgs")], alternativeRepresentations: [])
    }()

    private let textView = TextView()
    private var emojiLayers: [InlineStickerItemLayer] = []
    private var isLite: Bool = false
    private var animatableContentObserver: AnimatableContentObserver?

    public required override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.wantsLayer = true
        self.material = .ultraDark
        self.blendingMode = .withinWindow
        self.state = .active

        addSubview(textView)

        textView.userInteractionEnabled = false
        textView.isSelectable = false
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(amount: Int64, context: any AccountContextProtocol, short: Bool) {
        let attr = NSMutableAttributedString()
        attr.append(string: "\(clown)", color: .white, font: .medium(.text))
        attr.insertEmbedded(.embeddedAnimated(Self.starCurrencyFile), for: clown)
        attr.append(string: " \(amount)", color: .white, font: .medium(.text))

        let textLayout = TextViewLayout(attr)
        textLayout.measure(width: .greatestFiniteMagnitude)

        textView.update(textLayout)
        textView.setFrameSize(textLayout.layoutSize)
        isLite = context.isLite(.emoji)
        updateEmoji(layout: textLayout, context: context)

        self.setFrameSize(NSMakeSize(textView.frame.width + 20, 30))
    }

    private func updateEmoji(layout: TextViewLayout, context: any AccountContextProtocol) {
        emojiLayers.forEach { $0.removeFromSuperlayer() }
        emojiLayers.removeAll()
        for item in layout.embeddedItems {
            guard let stickerItem = item.value as? InlineStickerItem, item.rect.width > 10, case let .attribute(emoji) = stickerItem.source else {
                continue
            }
            let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: item.rect.size, playPolicy: stickerItem.playPolicy ?? .loop, textColor: emoji.color ?? .white)
            layer.superview = textView
            textView.addEmbeddedLayer(layer)
            layer.frame = item.rect
            emojiLayers.append(layer)
        }
        updateListeners()
        updateAnimatableContent()
    }

    @objc private func updateAnimatableContent() {
        updateInlineStickerPlayback(emojiLayers, window: window, isLite: isLite)
    }

    private func updateListeners() {
        guard window != nil, !emojiLayers.isEmpty else {
            animatableContentObserver = nil
            return
        }
        if animatableContentObserver == nil {
            animatableContentObserver = AnimatableContentObserver()
        }
        animatableContentObserver?.update(for: self, target: self, selector: #selector(updateAnimatableContent), options: [.contentBounds, .documentFrame, .ownFrame])
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateListeners()
        updateAnimatableContent()
    }

    public override func layout() {
        super.layout()
        self.textView.centerY(x: 10)
        updateAnimatableContent()
    }
}
