import Cocoa
import TGUIKit
import TelegramCore
import InlineStickerLayer
import Localization
import TelegramContext
import InlineStickers
import TelegramUtils

final class StoryCaptionHostView: Control {

    enum State: Equatable {
        case concealed
        case revealed
    }

    struct Metrics: Equatable {
        let height: CGFloat
        let overflows: Bool
        let revealable: Bool
    }

    static let maxTextHeight: CGFloat = 208

    private(set) var state: State = .concealed

    private let scrollView = ScrollView()
    private var textView: StoryCaptionTextView?
    private let documentView = View()
    private var arguments: StoryArguments?
    private var inlineStickerItemViews: [InlineStickerItemLayer.Key: InlineStickerItemLayer] = [:]
    private var showMore: StoryCaptionTextView?
    private var boundsObserver: NSObjectProtocol?
    private var metrics: Metrics?
    private let animatableContentObserver = AnimatableContentObserver()

    required init(frame frameRect: NSRect) {
        scrollView.background = .clear
        super.init(frame: frameRect)
        addSubview(scrollView)
        scrollView.documentView = documentView

        boundsObserver = NotificationCenter.default.addObserver(forName: NSScrollView.boundsDidChangeNotification, object: scrollView.clipView, queue: nil, using: { [weak self] _ in
            self?.updateScroll()
        })

        scrollView.applyExternalScroll = { [weak self] event in
            if self?.arguments?.interaction.presentation.inTransition == true {
                self?.superview?.scrollWheel(with: event)
                return true
            }
            return false
        }
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if let boundsObserver {
            NotificationCenter.default.removeObserver(boundsObserver)
        }
    }

    private func updateScroll() {
        guard userInteractionEnabled else {
            return
        }
        switch state {
        case .concealed:
            if scrollView.clipView.bounds.minY > 5 {
                scrollView.clipView.scroll(to: .zero, animated: false)
                send(event: .Click)
            }
        case .revealed:
            if scrollView.clipView.bounds.minY < -5 {
                scrollView.clipView.scroll(to: .zero, animated: false)
                send(event: .Click)
            }
        }
    }

    override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    func update(text: String, entities: [MessageTextEntity], context: any AccountContextProtocol, state: State, width storyWidth: CGFloat, transition: ContainedViewLayoutTransition, toggleState: @escaping (State) -> Void, arguments: StoryArguments?) -> Metrics {

        self.state = state
        self.arguments = arguments

        let attributed = StoriesHooks.shared.applyMessageEntities(entities, text, context, StoryMessageEntitiesOptions(
            fontSize: darkAppearance.fontSize,
            textColor: darkAppearance.colors.text,
            linkColor: darkAppearance.colors.text,
            monospacedPre: darkAppearance.colors.text,
            monospacedCode: darkAppearance.colors.text,
            underlineLinks: true,
            openInfo: { [weak arguments, weak self] peerId, toChat, messageId, initialAction in
                if toChat {
                    arguments?.openChat(peerId, messageId, initialAction)
                } else if let view = self {
                    arguments?.openPeerInfo(peerId, view)
                }
            },
            hashtag: arguments?.hashtag ?? { _ in }
        )).mutableCopy() as! NSMutableAttributedString

        InlineStickerItem.apply(to: attributed, associatedMedia: [:], entities: entities, isPremium: context.isPremium)

        let content = StoryCaptionContent(attributed)
        let width = storyWidth - 20
        let lineLimit = state == .revealed ? nil : 2
        let selectionColor = darkAppearance.colors.grayText
        let spoilerColor = darkAppearance.colors.text
        var shape = content.measure(width: width, lineLimit: lineLimit)
        let overflows = shape.truncated
        var reserve: CGFloat = 0
        let interactions = LinkHooks.shared.globalLinkExecutor()

        if overflows {
            set(cursor: NSCursor.pointingHand, for: .Hover)
            set(cursor: NSCursor.pointingHand, for: .Highlight)
        } else {
            set(cursor: NSCursor.arrow, for: .Hover)
            set(cursor: NSCursor.arrow, for: .Highlight)
        }

        if overflows, state != .revealed {

            let moreText = NSAttributedString.initialize(string: L.storyItem.textShowMore, color: darkAppearance.colors.text, font: .bold(.text))
            let moreContent = StoryCaptionContent(moreText)
            let moreShape = moreContent.measure(width: .greatestFiniteMagnitude, lineLimit: nil)
            let current: StoryCaptionTextView
            let isNew: Bool
            if let view = self.showMore, view.content.original.isEqual(to: moreText) {
                current = view
                isNew = false
            } else {
                self.showMore?.removeFromSuperview()
                current = StoryCaptionTextView(frame: CGRect(origin: .zero, size: moreShape.size), content: moreContent,
                                               shape: moreShape, width: .greatestFiniteMagnitude, lineLimit: nil,
                                               selectionColor: presentation.colors.selectText, spoilerColor: spoilerColor)
                self.showMore = current
                self.documentView.addSubview(current)
                current.set(handler: { _ in toggleState(.revealed) }, for: .Click)
                isNew = true
            }
            reserve = moreShape.size.width
            shape = content.measure(width: width, lineLimit: lineLimit, reserve: reserve)

            if isNew {
                current.setFrameOrigin(NSMakePoint(documentView.frame.width - current.frame.width - 10, documentView.frame.height - current.frame.height - 10))
                if transition.isAnimated {
                    current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
            }

        } else if let view = self.showMore {
            performSubviewRemoval(view, animated: transition.isAnimated)
            self.showMore = nil
        }

        if self.textView?.content.original != content.original || self.textView?.lineCount != shape.lines.count {
            let textView = StoryCaptionTextView(frame: CGRect(origin: NSMakePoint(10, 5), size: shape.size),
                                                content: content, shape: shape, width: width, lineLimit: lineLimit,
                                                reserve: reserve, selectionColor: selectionColor, spoilerColor: spoilerColor)
            textView.interactions = interactions
            if let current = self.textView {
                performSubviewRemoval(current, animated: transition.isAnimated)
                self.textView = nil
            }
            self.documentView.addSubview(textView, positioned: .below, relativeTo: showMore)
            if transition.isAnimated {
                textView.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
            self.textView = textView
        }

        removeAllHandlers()
        set(handler: { _ in
            toggleState(state == .revealed ? .concealed : .revealed)
        }, for: .Click)
        let revealable = state == .concealed && overflows
        let cantReveal = state == .concealed && !overflows

        userInteractionEnabled = revealable || state == .revealed
        isAccessibilityDecorative = !revealable
        setAccessibilityLabel(revealable ? L.voiceOver.commonExpand : nil)
        textView?.userInteractionEnabled = state == .revealed || cantReveal
        isEventLess = !userInteractionEnabled

        if let textView = self.textView {
            let markers = StoryCaptionSurface.markerRects(content: content, shape: shape)
            updateInlineStickers(context: context, view: textView, markers: markers)
        }

        textView?.resize(storyWidth - 20)
        let height = min((textView?.frame.height ?? 0) + 20, StoryCaptionHostView.maxTextHeight + 20)
        let size = NSMakeSize(storyWidth, height)
        updateLayout(size: size, transition: transition)
        let result = Metrics(height: height, overflows: overflows, revealable: revealable)
        metrics = result
        return result
    }

    func resize(width storyWidth: CGFloat, transition: ContainedViewLayoutTransition) -> Metrics? {
        guard let textView = textView, let last = metrics else {
            return nil
        }
        textView.resize(storyWidth - 20)
        let height = min(textView.frame.height + 20, StoryCaptionHostView.maxTextHeight + 20)
        updateLayout(size: NSMakeSize(storyWidth, height), transition: transition)
        let result = Metrics(height: height, overflows: last.overflows, revealable: last.revealable)
        metrics = result
        return result
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        guard let textView = textView else {
            return
        }
        transition.updateFrame(view: documentView, frame: NSMakeRect(0, 0, size.width, textView.frame.height + 10))
        transition.updateFrame(view: scrollView.contentView, frame: documentView.bounds)
        transition.updateFrame(view: scrollView, frame: size.bounds)

        textView.resize(size.width - 20)
        transition.updateFrame(view: textView, frame: CGRect(origin: NSMakePoint(10, 10), size: textView.frame.size))

        if let view = self.showMore {
            transition.updateFrame(view: view, frame: CGRect(origin: NSMakePoint(documentView.frame.width - view.frame.width - 10, documentView.frame.height - view.frame.height), size: view.frame.size))
        }
    }

    func updateInlineStickers(context: any AccountContextProtocol, view textView: StoryCaptionTextView, markers: [StoryCaptionSurface.Marker]) {

        let textColor = darkAppearance.colors.text

        var validIds: [InlineStickerItemLayer.Key] = []
        var index: Int = textView.hashValue

        for item in markers {
            if let stickerItem = item.value as? InlineStickerItem, case let .attribute(emoji) = stickerItem.source {

                let id = InlineStickerItemLayer.Key(id: emoji.fileId, index: index)
                validIds.append(id)

                let rect = item.rect
                let view: InlineStickerItemLayer
                if let current = self.inlineStickerItemViews[id], current.frame.size == rect.size {
                    view = current
                } else {
                    self.inlineStickerItemViews[id]?.removeFromSuperlayer()
                    view = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: rect.size, textColor: textColor)
                    self.inlineStickerItemViews[id] = view
                    view.superview = textView
                    textView.addEmbeddedLayer(view)
                }
                index += 1
                var isKeyWindow: Bool = false
                if let window = window {
                    if !window.canBecomeKey {
                        isKeyWindow = true
                    } else {
                        isKeyWindow = window.isKeyWindow
                    }
                }
                view.isPlayable = NSIntersectsRect(rect, textView.visibleRect) && isKeyWindow
                view.frame = rect
            }
        }

        var removeKeys: [InlineStickerItemLayer.Key] = []
        for (key, itemLayer) in self.inlineStickerItemViews {
            if !validIds.contains(key) {
                removeKeys.append(key)
                itemLayer.removeFromSuperlayer()
            }
        }
        for key in removeKeys {
            self.inlineStickerItemViews.removeValue(forKey: key)
        }

        updateAnimatableContent()
    }

    @objc func updateAnimatableContent() -> Void {
        var isKeyWindow: Bool = false
        if let window = window {
            if !window.canBecomeKey {
                isKeyWindow = true
            } else {
                isKeyWindow = window.isKeyWindow
            }
        }
        for layer in inlineStickerItemViews.values {
            layer.isPlayable = isKeyWindow
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateListeners()
        updateAnimatableContent()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        updateListeners()
        updateAnimatableContent()
    }

    private func updateListeners() {
        animatableContentObserver.update(for: self, target: self, selector: #selector(updateAnimatableContent), options: [.contentBounds, .documentFrame, .ownFrame])
    }
}
