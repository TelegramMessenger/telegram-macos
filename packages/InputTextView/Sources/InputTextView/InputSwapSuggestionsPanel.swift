import Cocoa
import Foundation
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import QuartzCore
import Strings
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomUI

private func customEmojiAltText(_ file: TelegramMediaFile) -> String? {
    for attr in file.attributes {
        if case let .CustomEmoji(_, _, alt, _) = attr {
            return alt
        }
    }
    return nil
}

final class LoomAnimatedClueLayer: LoomHostedLayer {
    let layer = CALayer()
    private let account: Account
    private let file: TelegramMediaFile
    private weak var hostView: NSView?
    private var sticker: InlineStickerItemLayer?
    private var size: CGSize = .zero
    private var playable = false

    init(account: Account, file: TelegramMediaFile) {
        self.account = account
        self.file = file
    }

    var playsMedia: Bool { true }

    func hosted(in view: NSView?) {
        hostView = view
        sticker?.superview = view
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        sticker?.isPlayable = playable && !TelegramUtilsHooks.shared.isLite(.emoji)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard self.size != size, size.width > 0, size.height > 0 else { return }
        self.size = size
        sticker?.removeFromSuperlayer()
        let sticker = InlineStickerItemLayer(account: account, file: file, size: size)
        sticker.superview = hostView
        sticker.frame = CGRect(origin: .zero, size: size)
        sticker.isPlayable = playable && !TelegramUtilsHooks.shared.isLite(.emoji)
        layer.addSublayer(sticker)
        self.sticker = sticker
    }
}

public final class InputSwapSuggestionsPanel: View {

    private static let mediaPrefix = "swapClue:"

    private let inputView: UITextView
    private let textContent: NSClipView
    private let context: any AccountContextProtocol
    private let containerView = View()
    private var screen: LoomEmbeddedScreen?
    private weak var relativeView: NSView?
    private let presentation: TelegramPresentationTheme
    private let backgroundLayer = SimpleShapeLayer()
    private let highlightRect: (NSRange, Bool) -> NSRect
    public var allowsSelection: ((NSRange, String) -> Bool)?

    private var range: NSRange?
    private var filesById: [String: TelegramMediaFile] = [:]
    private var filesByMedia: [String: TelegramMediaFile] = [:]
    private var pushed: Value?

    public init(inputView: UITextView, textContent: NSClipView, relativeView: NSView, window: Window, context: any AccountContextProtocol, presentation: TelegramPresentationTheme = theme, highlightRect: @escaping (NSRange, Bool) -> NSRect) {
        self.textContent = textContent
        self.highlightRect = highlightRect
        self.inputView = inputView
        self.context = context
        self.relativeView = relativeView
        self.presentation = presentation
        super.init(frame: .zero)
        addSubview(containerView)

        self.layer?.addSublayer(backgroundLayer)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(updateAfterScroll), name: NSView.boundsDidChangeNotification, object: textContent)

        containerView.layer?.cornerRadius = 10
        containerView.layer?.backgroundColor = .clear

        self.backgroundLayer.shadowColor = NSColor(white: 0.0, alpha: 1.0).cgColor
        self.backgroundLayer.shadowOffset = CGSize(width: 0.0, height: 2.0)
        self.backgroundLayer.shadowRadius = 3
        self.backgroundLayer.shadowOpacity = 0.15
        self.backgroundLayer.fillColor = presentation.colors.background.cgColor

        if let environment = (context as? LoomUIContextProviding)?.loomUI,
           let source = LoomScreenRegistry.entry("input.swap.suggestions")?.source,
           let screen = LoomEmbeddedScreen(
               source,
               environment: environment,
               account: context as AnyObject,
               frame: .zero,
               state: ["rows": .list([])],
               layers: { [weak self] element in
                   guard let self, let file = self.filesByMedia[element.style.image] else { return nil }
                   return LoomAnimatedClueLayer(account: self.context.account, file: file)
               }
           ) {
            screen.presentationOverride = presentation
            screen.onEvent = { [weak self] name, args in
                guard name == "select", let id = args.first?.asString else { return }
                self?.select(id: id)
            }
            containerView.addSubview(screen.view)
            self.screen = screen
        }
    }

    private func select(id: String) {
        guard let file = filesById[id] else { return }
        let textInputState = inputView.interactions.presentation.textInputState()
        if let stringRange = AppActions.perform(.inputTextViewContextQueryRange, context, (textInputState, false)) ?? nil {
            let inputText = textInputState.inputText

            var range = NSRange(string: inputText, range: stringRange)

            let attach = NSMutableAttributedString()

            let replacementText = inputText.nsstring.substring(with: range)
            guard allowsSelection?(range, replacementText) != false else { return }

            let symbolLength = range.length
            var acceptedLast: Bool = false
            while range.location >= 0 {
                let previous = NSMakeRange(max(0, range.location), symbolLength)
                let isAnimated = textInputState.isAnimatedEmoji(at: previous)
                if inputText.nsstring.substring(with: previous) == replacementText, !isAnimated {
                    attach.append(.makeAnimated(file, text: replacementText))
                    range.location -= previous.length
                    range.length += previous.length
                    acceptedLast = true
                } else {
                    break
                }
            }
            if acceptedLast {
                range.location += symbolLength
                range.length -= symbolLength
            }
            inputView.insertText(attach, range: range.lowerBound ..< range.upperBound)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    public override func cursorUpdate(with event: NSEvent) {
        super.cursorUpdate(with: event)
        NSCursor.arrow.set()
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    public func apply(_ items: [TelegramMediaFile], range: NSRange, animated: Bool, isNew: Bool) {
        guard let relativeView = relativeView else {
            return
        }

        self.range = range

        relativeView.addSubview(self)
        let size = NSMakeSize(min(40 * 5 + 20, CGFloat(items.count) * 40) + 10, 55)
        let rect = self.highlightRect(range, false)

        let convert = inputView.convert(rect, to: relativeView)

        var seen: [Int64: Int] = [:]
        var nextById: [String: TelegramMediaFile] = [:]
        var nextByMedia: [String: TelegramMediaFile] = [:]
        var records: [Value] = []
        records.reserveCapacity(items.count)
        for file in items {
            let rawId = file.fileId.id
            let count = seen[rawId, default: 0]
            seen[rawId] = count + 1
            let id = count == 0 ? "\(rawId)" : "\(rawId).\(count)"
            let media = Self.mediaPrefix + id + ":" + file.resource.id.stringRepresentation
            nextById[id] = file
            nextByMedia[media] = file
            let label = customEmojiAltText(file) ?? file.stickerText ?? L.voiceOver.commonEmoji
            records.append(.record([
                "id": .string(id),
                "media": .string(media),
                "label": .string(label),
            ]))
        }
        filesById = nextById
        filesByMedia = nextByMedia

        let value = Value.list(records)
        if let screen, value != pushed {
            pushed = value
            let duration = screen.view.structuralAnimation
            if !animated { screen.view.structuralAnimation = 0 }
            CATransaction.begin()
            CATransaction.setDisableActions(!animated)
            _ = screen.handle("update", [value])
            screen.view.updateNow()
            CATransaction.commit()
            screen.view.structuralAnimation = duration
        }

        var frame = CGRect(origin: NSMakePoint(convert.midX - size.width / 2, convert.minY - size.height), size: size)

        frame.origin.x = min(max(10, frame.origin.x), relativeView.frame.width - size.width - 10)

        let transition: ContainedViewLayoutTransition
        if animated && !isNew {
            transition = .animated(duration: 0.2, curve: .easeOut)
        } else {
            transition = .immediate
        }
        if isNew {
            self.frame = frame
            if animated {
                self.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
        } else {
            transition.updateFrame(view: self, frame: frame)
        }
        self.updateLayout(size: size, transition: transition)
        self.updateRect(transition: transition)
    }

    @objc private func updateAfterScroll() {
        self.updateRect(transition: .immediate)
    }

    public func updateRect(transition: ContainedViewLayoutTransition) {
        guard let relativeView = relativeView, let range = self.range else {
            return
        }

        let size = self.frame.size
        let rect = self.highlightRect(range, false)
        let convert = inputView.convert(rect, to: relativeView)

        let mid = convert.midX - size.width / 2

        var frame = CGRect(origin: NSMakePoint(mid, convert.minY - size.height), size: self.frame.size)
        frame.origin.x = min(max(10, frame.origin.x), relativeView.frame.width - size.width - 10)
        transition.updateFrame(view: self, frame: frame)
        updateLayout(size: size, transition: transition)

        let x = containerView.frame.width / 2 - (frame.minX - mid)

        self.isHidden = !NSPointInRect(NSMakePoint(rect.midX, rect.midY), textContent.documentVisibleRect)

        adjustBackground(relativePositionX: x, animated: transition.isAnimated)
    }

    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        containerView.setFrameSize(NSMakeSize(size.width - 10, size.height - 15))
        transition.updateFrame(view: containerView, frame: CGRect(origin: NSMakePoint(5, 5), size: containerView.frame.size))
        if let screenView = screen?.view {
            screenView.setFrameSize(containerView.frame.size)
            transition.updateFrame(view: screenView, frame: containerView.bounds)
        }
    }

    public func close(animated: Bool) {
        performSubviewRemoval(self, animated: animated)
    }

    public func adjustBackground(relativePositionX: CGFloat, animated: Bool) {
        let size = NSMakeSize(containerView.frame.width, frame.height - 10)
        if size.width.isZero {
            return
        }

        let radius: CGFloat = 10.0
        let notchSize = CGSize(width: 19.0, height: 7.5)

        let path = CGMutablePath()
        path.move(to: CGPoint(x: radius, y: 0.0))
        path.addArc(tangent1End: CGPoint(x: 0.0, y: 0.0), tangent2End: CGPoint(x: 0.0, y: radius), radius: radius)
        path.addLine(to: CGPoint(x: 0.0, y: size.height - notchSize.height - radius))
        path.addArc(tangent1End: CGPoint(x: 0.0, y: size.height - notchSize.height), tangent2End: CGPoint(x: radius, y: size.height - notchSize.height), radius: radius)

        let notchBase = CGPoint(x: min(size.width - radius - notchSize.width, max(radius, floor(relativePositionX - notchSize.width / 2.0))), y: size.height - notchSize.height)
        path.addLine(to: notchBase)
        path.addCurve(to: CGPoint(x: notchBase.x + 7.49968, y: notchBase.y + 5.32576), control1: CGPoint(x: notchBase.x + 2.10085, y: notchBase.y + 0.0), control2: CGPoint(x: notchBase.x + 5.41005, y: notchBase.y + 3.11103))
        path.addCurve(to: CGPoint(x: notchBase.x + 8.95665, y: notchBase.y + 6.61485), control1: CGPoint(x: notchBase.x + 8.2352, y: notchBase.y + 6.10531), control2: CGPoint(x: notchBase.x + 8.60297, y: notchBase.y + 6.49509))
        path.addCurve(to: CGPoint(x: notchBase.x + 9.91544, y: notchBase.y + 6.61599), control1: CGPoint(x: notchBase.x + 9.29432, y: notchBase.y + 6.72919), control2: CGPoint(x: notchBase.x + 9.5775, y: notchBase.y + 6.72953))
        path.addCurve(to: CGPoint(x: notchBase.x + 11.3772, y: notchBase.y + 5.32853), control1: CGPoint(x: notchBase.x + 10.2694, y: notchBase.y + 6.49707), control2: CGPoint(x: notchBase.x + 10.6387, y: notchBase.y + 6.10756))
        path.addCurve(to: CGPoint(x: notchBase.x + 19.0, y: notchBase.y + 0.0), control1: CGPoint(x: notchBase.x + 13.477, y: notchBase.y + 3.11363), control2: CGPoint(x: notchBase.x + 16.817, y: notchBase.y + 0.0))

        path.addLine(to: CGPoint(x: size.width - radius, y: size.height - notchSize.height))
        path.addArc(tangent1End: CGPoint(x: size.width, y: size.height - notchSize.height), tangent2End: CGPoint(x: size.width, y: size.height - notchSize.height - radius), radius: radius)
        path.addLine(to: CGPoint(x: size.width, y: radius))
        path.addArc(tangent1End: CGPoint(x: size.width, y: 0.0), tangent2End: CGPoint(x: size.width - radius, y: 0.0), radius: radius)
        path.addLine(to: CGPoint(x: radius, y: 0.0))

        CATransaction.begin()
        self.backgroundLayer.frame = CGRect(origin: CGPoint(x: 5, y: 5), size: size)
        self.backgroundLayer.path = path
        self.backgroundLayer.shadowPath = path

        if animated {
            self.backgroundLayer.animateFrameFast()
            self.backgroundLayer.animatePath()
            self.backgroundLayer.animateShadow()
        }
        CATransaction.commit()
    }
}

public func InputSwapSuggestionsPanelItems(_ query: String, peerId: PeerId, context: any AccountContextProtocol, ignorePremium: Bool = false) -> Signal<[TelegramMediaFile], NoError> {

    let query = query.emojiUnmodified

    if !ignorePremium {
        if (peerId != context.peerId && !context.isPremium) || !FastSettings.suggestSwapEmoji {
            return .single([])
        }
    }

    let boxKey = ValueBoxKey(query)
    let searchQuery: ItemCollectionSearchQuery = .exact(boxKey)

    let animated = context.account.postbox.transaction { transaction in
        return transaction.searchItemCollection(namespace: Namespaces.ItemCollection.CloudEmojiPacks, query: searchQuery)
    } |> map {
        $0.compactMap({ $0 as? StickerPackItem })
    }

    let featured: Signal<[StickerPackItem], NoError> = context.account.viewTracker.featuredEmojiPacks() |> map {
        $0.reduce([], { current, value in
            return current + value.topItems
        })
    }
    let recentlyUsed = recentUsedEmoji(postbox: context.account.postbox)

    return combineLatest(animated, featured, recentlyUsed) |> map { animated, featured, recentlyUsed in

        var foundItems: [StickerPackItem] = []

        foundItems.append(contentsOf: animated)
        foundItems.append(contentsOf: featured.filter { item in
            return customEmojiAltText(item.file._parse())?.fixed == query.fixed
        })
        foundItems = foundItems.reduce([], { current, value in
            if !current.contains(where: { $0.file.fileId == value.file.fileId }) {
                return current + [value]
            } else {
                return current
            }
        }).sorted(by: { lhs, rhs in
            let lhsIndex = recentlyUsed.animated.firstIndex(where: { $0 == lhs.file.fileId })
            let rhsIndex = recentlyUsed.animated.firstIndex(where: { $0 == rhs.file.fileId })

            if let lhsIndex = lhsIndex, let rhsIndex = rhsIndex {
                return lhsIndex < rhsIndex
            } else if lhsIndex != nil {
                return true
            } else {
                return false
            }
        })

        return foundItems.map { $0.file._parse() }
    }
}
