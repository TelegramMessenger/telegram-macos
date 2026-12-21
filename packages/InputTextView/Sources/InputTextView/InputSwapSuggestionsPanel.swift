import Cocoa
import LoomAppKit
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import QuartzCore
import Strings
import TelegramContext
import InputView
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

public final class InputSwapSuggestionsPanel {

    private static let mediaPrefix = "swapClue:"

    private let inputView: InputEditingSession
    private let textContent: NSClipView
    private let context: any AccountContextProtocol
    private var screen: LoomEmbeddedScreen?
    private weak var anchorView: NSView?
    private weak var relativeView: NSView?
    private let highlightRect: (NSRange, Bool) -> NSRect
    public var allowsSelection: ((NSRange, String) -> Bool)?

    private var range: NSRange?
    private var filesById: [String: TelegramMediaFile] = [:]
    private var filesByMedia: [String: TelegramMediaFile] = [:]
    private var pushed: Value?
    private var placement: LoomRecord?
    private var scrollObserver: NSObjectProtocol?

    public init(inputView: InputEditingSession, anchorView: NSView, textContent: NSClipView, relativeView: NSView, window _: Window, context: any AccountContextProtocol, presentation: TelegramPresentationTheme = theme, highlightRect: @escaping (NSRange, Bool) -> NSRect) {
        self.textContent = textContent
        self.highlightRect = highlightRect
        self.inputView = inputView
        self.anchorView = anchorView
        self.context = context
        self.relativeView = relativeView
        scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: textContent, queue: nil) { [weak self] _ in
            self?.updateRect(transition: .immediate)
        }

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
                switch (name, args.first) {
                case ("select", .string(let id)?): self?.select(id: id)
                case ("placement", .record(let placement)?): self?.placement = placement
                default: break
                }
            }
            screen.view.layer?.masksToBounds = true
            if #available(macOS 14.0, *) {
                screen.view.clipsToBounds = true
            }
            self.screen = screen
        }
    }

    private func select(id: String) {
        guard let file = filesById[id] else { return }
        let draft = inputView.interactions.presentation
        let textInputState = draft.textInputState()
        guard let stringRange = AppActions.perform(.inputTextViewContextQueryRange, context, (textInputState, false)) ?? nil else { return }

        let query = NSRange(string: textInputState.inputText, range: stringRange)
        let text = textInputState.inputText as NSString
        guard query.location <= text.length, query.length <= text.length - query.location else { return }
        let replacementText = text.substring(with: query)
        let allowed = allowsSelection?(query, replacementText) != false
        func draftIsCurrent() -> Bool {
            let current = inputView.interactions.presentation
            return current == draft && NSMaxRange(query) <= current.length
        }
        guard let screen, draftIsCurrent() else { return }

        let runtime = LoomRuntime(document: screen.view.runtime.document, lazy: true, trust: screen.trust)
        guard runtime.handle("beginReplacement", [.int(query.location), .int(query.length), .bool(allowed)]) else { return }
        while case let .record(step)? = runtime.value(of: "replacementRun") {
            if case let .int(location)? = step["next"] {
                guard location >= 0, location <= query.location, query.length <= text.length - location else { return }
                let candidate = NSRange(location: location, length: query.length)
                let animated = textInputState.isAnimatedEmoji(at: candidate)
                let matches = text.substring(with: candidate) == replacementText
                guard runtime.handle("replacementCandidate", [.bool(matches), .bool(animated)]) else { return }
                continue
            }

            guard case let .int(start)? = step["start"], start >= 0, start <= query.location,
                  case let .int(count)? = step["count"], count >= 0, draftIsCurrent() else { return }
            var replacement = Updated_ChatTextInputState()
            for _ in 0 ..< count {
                replacement = replacement.appending(.animated(file, text: replacementText))
            }
            inputView.insertText(replacement, range: start ..< NSMaxRange(query))
            return
        }
    }

    deinit {
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
    }

    public func apply(_ items: [TelegramMediaFile], range: NSRange, animated: Bool, isNew: Bool) {
        guard let relativeView, let screen else { return }

        self.range = range
        relativeView.addSubview(screen.view)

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
            records.append(.record([
                "id": .string(id),
                "media": .string(media),
                "alt": customEmojiAltText(file).map(Value.string) ?? .null,
                "stickerText": file.stickerText.map(Value.string) ?? .null,
            ]))
        }
        filesById = nextById
        filesByMedia = nextByMedia

        let value = Value.list(records)
        let nextRows = value != pushed ? value : .null
        pushed = value
        let structuralAnimation = screen.view.structuralAnimation
        if !animated { screen.view.structuralAnimation = 0 }
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
        place(transition: transition, first: isNew, nextRows: nextRows)
        CATransaction.commit()
        screen.view.structuralAnimation = structuralAnimation
    }

    public func updateRect(transition: ContainedViewLayoutTransition) {
        place(transition: transition, first: false, nextRows: .null)
    }

    private func place(transition: ContainedViewLayoutTransition, first: Bool, nextRows: Value) {
        guard let anchorView, let relativeView, let range, let screen else { return }
        let rect = highlightRect(range, false)
        let anchor = anchorView.convert(rect, to: relativeView)
        let visible = NSPointInRect(NSPoint(x: rect.midX, y: rect.midY), textContent.documentVisibleRect)
        placement = nil
        screen.view.runtime.handle("place", [
            .double(Double(anchor.midX)), .double(Double(anchor.minY)), .double(Double(relativeView.frame.width)),
            .bool(visible), .bool(transition.isAnimated), .bool(first), nextRows,
        ])
        if let placement { applyPlacement(placement, to: screen.view, transition: transition) }
        screen.view.updateNow()
    }

    private func applyPlacement(_ placement: LoomRecord, to view: LoomView, transition: ContainedViewLayoutTransition) {
        guard let x = placement["x"]?.asFiniteDouble, let y = placement["y"]?.asFiniteDouble,
              let width = placement["w"]?.asFiniteDouble, let height = placement["h"]?.asFiniteDouble else { return }
        let transition: ContainedViewLayoutTransition = placement["move"]?.isTruthy == true ? transition : .immediate
        view.isHidden = placement["visible"]?.isTruthy != true
        transition.updateFrame(view: view, frame: NSRect(x: x, y: y, width: width, height: height))
    }

    public func removeFromSuperview() {
        screen?.view.removeFromSuperview()
    }

    public func close(animated: Bool) {
        guard let view = screen?.view else { return }
        performSubviewRemoval(view, animated: animated, completed: { [self] _ in
            withExtendedLifetime(self) {}
        })
    }
}
private let emojiSwapQueue = Queue(name: "EmojiSwapSuggestions", qos: .utility)

private extension TelegramEngine {
    func emojiSwapCandidates(_ query: String) -> Signal<([StickerPackItem], [StickerPackItem], RecentUsedEmoji), NoError> {
        let installed = account.postbox.transaction { transaction in
            transaction.searchItemCollection(namespace: Namespaces.ItemCollection.CloudEmojiPacks, query: .exact(ValueBoxKey(query)))
                .compactMap { $0 as? StickerPackItem }
        }
        let featured = account.viewTracker.featuredEmojiPacks() |> map { $0.flatMap(\.topItems) }
        return combineLatest(queue: emojiSwapQueue, installed, featured, recentUsedEmoji(postbox: account.postbox))
    }
}

private func swapIdentity(_ id: MediaId) -> Value {
    .string("\(id.namespace):\(id.id)")
}

public func InputSwapSuggestionsPanelItems(_ query: String, peerId: PeerId, context: any AccountContextProtocol, ignorePremium: Bool = false) -> Signal<[TelegramMediaFile], NoError> {
    guard let source = LoomScreenRegistry.entry("input.swap.suggestions")?.source,
          let document = try? source.bundledDocument() else { return .single([]) }
    let runtime = LoomRuntime(document: document, lazy: true, trust: .app)
    runtime.handle("eligibility", [.bool(ignorePremium), .bool(peerId == context.peerId), .bool(context.isPremium), .bool(FastSettings.suggestSwapEmoji)])
    guard runtime.value(of: "permitted")?.isTruthy == true else { return .single([]) }

    let query = query.emojiUnmodified
    return context.engine.emojiSwapCandidates(query) |> map { installed, featured, recent in
        let local = installed.map { swapIdentity($0.file.fileId) }
        let other: [Value] = featured.map { item in
            .record([
                "id": swapIdentity(item.file.fileId),
                "alt": customEmojiAltText(item.file._parse()).map(Value.string) ?? .null,
            ])
        }
        runtime.handle("rank", [.list(local), .list(other), .list(recent.animated.map(swapIdentity)), .string(query)])
        guard case let .list(indices)? = runtime.value(of: "ranked") else { return [] }
        let items = installed + featured
        return indices.compactMap { position in
            guard case let .int(index) = position, items.indices.contains(index) else { return nil }
            return items[index].file._parse()
        }
    }
}
