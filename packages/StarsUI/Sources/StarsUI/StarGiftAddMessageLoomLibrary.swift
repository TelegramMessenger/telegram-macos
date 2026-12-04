import Cocoa
import TGUIKit
import UniqueGiftBackground
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import InputView
import InputTextView
import InlineStickerLayer
import InAppSettings
import ShortPeerRow
import LoomCore
import LoomTelegram
import LoomUI

public enum StarGiftAddMessageLoomLibrary {
    struct Configuration {
        let initialState: [String: Value]
        let libraries: LoomLibraries
        let layers: LoomHostedLayerFactory
        let media: LoomNativeControlFactory
        let images: LoomImageSource
        let hostTextRegistry: LoomHostText
        let onResult: (Value) -> Void
    }

    static func make(
        context: any AccountContextProtocol,
        gift: StarGift.UniqueGift,
        toPeer: EnginePeer,
        initialText: Updated_ChatTextInputState,
        isPublic: Bool,
        send: @escaping (Updated_ChatTextInputState, Bool) -> Void
    ) -> Configuration {
        let session = Session(
            context: context,
            gift: gift,
            toPeer: toPeer,
            initialText: initialText,
            send: send
        )
        let libraries = LoomLibraries([LoomTelegramLibraries.starGiftAddMessage])
        libraries.implementSource("starGiftAddMessage.draft") { _, _, update in
            let id = session.addDraftObserver(update)
            update(session.draftValue())
            let appearance = (appearanceSignal |> deliverOnMainQueue).start(next: { _ in
                update(session.draftValue())
            })
            return {
                appearance.dispose()
                session.removeDraftObserver(id)
            }
        }
        libraries.implementAction("starGiftAddMessage.send") { args, call in
            guard args.count >= 2 else { return }
            let event = args[0].text
            let makePublic = args[1].isTruthy
            session.performSend(event: event, isPublic: makePublic, call: call)
        }
        libraries.implementAction("starGiftAddMessage.pickEmoji") { [weak session] args, call in
            guard let session, let id = args.first?.text,
                  let view = call.origin as? LoomView,
                  let anchor = view.popoverAnchor(id: id) else { return }
            session.pickEmoji(anchor: anchor)
        }
        let layers: LoomHostedLayerFactory = { element in
            session.makeHostedLayer(element.style.image)
        }
        let media: LoomNativeControlFactory = { element, onChange in
            switch element.style.image {
            case "starGiftAddMessage:input":
                return session.makeInputControl(onSend: { onChange(.bool(true)) })
            default:
                return nil
            }
        }
        return Configuration(
            initialState: ["isPublic": .bool(isPublic)],
            libraries: libraries,
            layers: layers,
            media: media,
            images: session.images,
            hostTextRegistry: session.headerText.registry,
            onResult: { result in
                if result == .bool(true) {
                    session.deliverResult()
                }
            }
        )
    }

    private final class Session {
        let context: any AccountContextProtocol
        let gift: StarGift.UniqueGift
        let toPeer: EnginePeer
        let send: (Updated_ChatTextInputState, Bool) -> Void
        let maxTextLength: Int32
        let backgroundContent: UniqueGiftBackgroundContent?
        let stickerFile: TelegramMediaFile?
        let ribbonColors: [NSColor]
        let backdropTitleColor: NSColor?
        let avatars: LoomPeerAvatars
        let headerText = StarGiftAddMessageHeaderText()
        lazy var messageText = GiftMessageLoomText(registry: headerText.registry)
        lazy var backdrops = UniqueGiftLoomImages(context: context, fallback: avatars)
        lazy var images = GiftLoomImages(owner: self, fallback: backdrops, handles: { $0.handlesImage($1) }, load: { $0.loadImage($1, size: $2, update: $3) },
                                        inlineMedia: { $0.messageText.makeInlineMedia($1, size: $2, context: $0.context) })

        private var textState: Updated_ChatTextInputState
        private var inputMetrics = AddMessageInputControl.Metrics(textHeight: InputMetrics.minimumTextHeight, rowHeight: InputMetrics.minimumCapsuleHeight)
        private var bubbleCache: (size: CGSize, image: CGImage)?
        private var submitted = false
        private var pendingResult: (text: Updated_ChatTextInputState, isPublic: Bool)?
        private var observers: [UUID: (Value) -> Void] = [:]
        private weak var inputControl: AddMessageInputControl?

        init(
            context: any AccountContextProtocol,
            gift: StarGift.UniqueGift,
            toPeer: EnginePeer,
            initialText: Updated_ChatTextInputState,
            send: @escaping (Updated_ChatTextInputState, Bool) -> Void
        ) {
            self.context = context
            self.gift = gift
            self.toPeer = toPeer
            self.textState = initialText
            self.send = send
            self.maxTextLength = context.appConfiguration.getGeneralValue("stargifts_message_length_max", orElse: 255)

            var outerColor: NSColor = theme.colors.accent
            var resolvedTitleColor: NSColor?
            var resolvedSticker: TelegramMediaFile? = gift.file
            for attribute in gift.attributes {
                switch attribute {
                case let .backdrop(_, _, _, outer, _, text, _):
                    outerColor = NSColor(UInt32(bitPattern: outer)).withAlphaComponent(1)
                    resolvedTitleColor = NSColor(UInt32(bitPattern: text))
                case let .model(_, file, _, _):
                    if resolvedSticker == nil {
                        resolvedSticker = file
                    }
                default:
                    break
                }
            }
            self.backgroundContent = UniqueGiftBackgroundContent(gift: gift)
            self.stickerFile = resolvedSticker
            self.ribbonColors = GiftRibbonPalette.collectible(outer: theme.contentFilter.apply(outerColor))
            self.backdropTitleColor = resolvedTitleColor

            let fallback = (context as? LoomUIContextProviding)?.loomImages
            let peerAvatars = LoomPeerAvatars(account: context.account, fallback: fallback)
            if let myPeer = context.myPeer {
                peerAvatars.update([myPeer])
            }
            self.avatars = peerAvatars
        }

        func addDraftObserver(_ observer: @escaping (Value) -> Void) -> UUID {
            let id = UUID()
            observers[id] = observer
            return id
        }

        func removeDraftObserver(_ id: UUID) {
            observers[id] = nil
        }

        private func publishDraft() {
            let value = draftValue()
            for observer in observers.values {
                observer(value)
            }
        }

        func draftValue() -> Value {
            let messageText = NSMutableAttributedString()
            if textState.string.isEmpty {
                messageText.append(string: L.starGift.addMessageYourMessage, color: NSColor.white.withAlphaComponent(0.6), font: .normal(theme.fontSize))
            } else {
                let parsed = textState.textInputState()
                let entities = parsed.messageTextEntities()
                let attr = (AppActions.perform(.starsApplyGiftMessagePreviewEntities, context, (entities, textState.string)) ?? NSAttributedString()).mutableCopy() as! NSMutableAttributedString
                InlineStickerItem.apply(to: attr, associatedMedia: parsed.inlineMedia, entities: entities, isPremium: context.isPremium)
                messageText.append(attr)
            }

            let message = self.messageText.layout(messageText, width: 200 - GiftMessageLoomText.widthInsets,
                                                  minimumHeight: 36, minimumFont: .normal(theme.fontSize))

            let capsuleHeight = max(inputMetrics.textHeight + InputMetrics.capsulePadding, InputMetrics.minimumCapsuleHeight)
            let remaining = Int(maxTextLength) - textState.inputText.string.count
            let input: [String: Value] = [
                "capsuleHeight": .double(Double(capsuleHeight)),
                "rowHeight": .double(Double(inputMetrics.rowHeight)),
                "textHeight": .double(Double(inputMetrics.textHeight)),
                "textTop": .double(Double(floorToScreenPixels(System.backingScale, (capsuleHeight - inputMetrics.textHeight) / 2))),
                "emojiWidth": .double(Double(InputMetrics.emojiSize.width)),
                "emojiHeight": .double(Double(InputMetrics.emojiSize.height)),
                "counter": .string(remaining < 5 ? String(max(remaining, -999)) : ""),
                "counterColor": .string(remaining < 0 ? "#fff4f2" : "#ffffff"),
                "sendColor": .string(StarGiftLoomFormat.hex(theme.colors.accentIcon)),
                "sendIcon": .string("starGiftAddMessage:send:" + StarGiftLoomFormat.hex(theme.colors.underSelectedColor)),
            ]
            var fields: [String: Value] = [
                "backdrop": .string(backgroundContent.map { backdrops.backdrop($0, style: .message(patternCenterY: 98, cornerRadius: 20)) } ?? ""),
                "avatar": .string(context.myPeer.map { LoomPeerAvatars.name($0.id) } ?? ""),
                "messageBody": .record(message.fields),
                "messageAccessibility": .string(message.accessibility),
                "inputHeight": .double(Double(capsuleHeight + InputMetrics.capsuleInset * 2)),
                "input": .record(input),
                "ribbonGlass": .bool(System.liquidGlass),
            ]
            let myName = context.myPeer?.compactDisplayTitle ?? ""
            let from = L.chat.serviceStarGiftFrom(myName)
            let title = "\(gift.title) #\(gift.number)"
            let color = backdropTitleColor.map { theme.contentFilter.apply($0) } ?? NSColor.white.withAlphaComponent(0.8)
            let fromAccessibility = TGUIKitAccessibility.trimmingTrailingChevron(from)
            let titleAccessibility = TGUIKitAccessibility.trimmingTrailingChevron(title)
            if let message = fields["messageAccessibility"]?.asString,
               fromAccessibility.contains(message) || titleAccessibility.contains(message) {
                fields["messageAccessibility"] = .string("")
            }
            fields["senderName"] = .string(myName)
            fields["fromAccessibility"] = .string(fromAccessibility)
            fields["fromCaption"] = headerText.record(id: "from", text: from, color: .white, font: .medium(.header))
            fields["titleText"] = .string(title)
            fields["titleAccessibility"] = .string(titleAccessibility)
            fields["titleColor"] = .string(StarGiftLoomFormat.hex(color))
            fields["titleCaption"] = headerText.record(id: "title", text: title, color: color, font: .medium(.text))
            return .record(fields)
        }

        func performSend(event: String, isPublic: Bool, call: LoomCall) {
            guard !submitted else { return }
            guard textState.inputText.string.count <= Int(maxTextLength) else {
                call.send(event, [.bool(false)])
                return
            }
            submitted = true
            pendingResult = (textState, isPublic)
            call.send(event, [.bool(true)])
        }

        func deliverResult() {
            guard let result = pendingResult else { return }
            pendingResult = nil
            DispatchQueue.main.async { [send] in
                send(result.text, result.isPublic)
            }
        }

        func makeHostedLayer(_ name: String) -> LoomHostedLayer? {
            switch name {
            case "starGiftAddMessage:sticker":
                guard let file = stickerFile else { return nil }
                return GiftStickerHost(account: context.account, file: file, playPolicy: .onceEnd)
            case "starGiftAddMessage:buttonStars":
                return GiftButtonTwinkleLayer()
            default:
                return nil
            }
        }

        func makeInputControl(onSend: @escaping () -> Void) -> LoomNativeControl {
            let control = AddMessageInputControl(
                context: context,
                initialText: textState,
                onUpdate: { [weak self] state, metrics in
                    guard let self else { return }
                    self.textState = state
                    self.inputMetrics = metrics
                    self.publishDraft()
                },
                onSend: onSend
            )
            self.inputControl = control
            let metrics = control.metrics
            if metrics != inputMetrics {
                inputMetrics = metrics
                DispatchQueue.main.async { [weak self] in
                    self?.publishDraft()
                }
            }
            return control
        }

        func pickEmoji(anchor: Control) {
            AppActions.perform(.starsShowEmojiPicker, context, (anchor, { [weak self] file, text in
                self?.inputControl?.insert(.makeAnimated(file, text: text))
            }, { [weak self] string in
                self?.inputControl?.insert(.initialize(string: string))
            }))
        }

        func handlesImage(_ name: String) -> Bool {
            name.hasPrefix("starGiftAddMessage:")
        }

        func loadImage(_ name: String, size: CGSize, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            switch name {
            case "starGiftAddMessage:toggleUnselected":
                update(generateChatGroupToggleUnselected(foregroundColor: NSColor.white.withAlphaComponent(0.8), backgroundColor: NSColor.black.withAlphaComponent(0.01)), false)
                return nil
            case "starGiftAddMessage:bubble":
                guard let image = bubbleImage(size: size) else { return nil }
                update(image, false)
                return nil
            case "starGiftAddMessage:emoji":
                update(TelegramThemeHooks.shared.image(.iconCustomEmojiSmall).precomposed(.white), false)
                return nil
            case "starGiftAddMessage:ribbonArt":
                update(GiftRibbonView.artwork(colors: ribbonColors, direction: .mirroredDiagonal, glass: System.liquidGlass), false)
                return nil
            case "starGiftAddMessage:ribbonText":
                update(GiftRibbonView.letteringImage(text: L.chat.serviceGiftRibbonGift, textColor: .white), false)
                return nil
            default:
                if name.hasPrefix("starGiftAddMessage:send") {
                    update(Self.sendIcon(), false)
                }
                return nil
            }
        }

        private func bubbleImage(size: CGSize) -> CGImage? {
            guard size.width > 0, size.height > 0 else { return nil }
            if let cached = bubbleCache, cached.size == size { return cached.image }
            let (source, insets) = messageBubbleImageModern(
                incoming: true,
                fillColor: NSColor.white.withAlphaComponent(0.15),
                strokeColor: .clear,
                neighbors: .none
            )
            let scale = System.backingScale
            guard let image = generateImage(size, contextGenerator: { size, context in
                context.clear(CGRect(origin: .zero, size: size))
                LoomImageTransform.drawSlice(source, in: context, bounds: CGRect(origin: .zero, size: size), insets: insets, scale: scale)
            }, scale: scale) else { return nil }
            bubbleCache = (size, image)
            return image
        }

        private static func sendIcon() -> CGImage? {
            let plane = TelegramThemeHooks.shared.image(.iconSendMessage).precomposed(theme.colors.underSelectedColor)
            return generateImage(NSMakeSize(16, 16), contextGenerator: { size, context in
                context.clear(size.bounds)
                context.draw(plane, in: size.bounds)
            })
        }
    }

    private enum InputMetrics {
        static let modalWidth: CGFloat = 340
        static let capsuleInset: CGFloat = 10
        static let textInset: CGFloat = 14
        static let buttonSize: CGFloat = 30
        static let buttonInset: CGFloat = 4
        static let gap: CGFloat = 6
        static let capsulePadding: CGFloat = 12
        static let minimumCapsuleHeight: CGFloat = 36
        static let minimumTextHeight: CGFloat = 18
        static let maximumTextHeight: CGFloat = 120

        static let emojiSize: CGSize = {
            let image = TelegramThemeHooks.shared.image(.iconCustomEmojiSmall).precomposed(.white)
            let scale = System.backingScale
            return CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        }()

        static var capsuleWidth: CGFloat {
            max(100, modalWidth - capsuleInset * 2)
        }

        static var textWidth: CGFloat {
            max(20, capsuleWidth - textInset - emojiSize.width - gap - buttonSize - buttonInset - gap)
        }
    }

    private final class AddMessageTextHostView: NSView {
        let textView: UITextView
        var onWidthChange: ((CGFloat) -> Void)?

        init(textView: UITextView) {
            self.textView = textView
            super.init(frame: .zero)
            addSubview(textView)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func layout() {
            super.layout()
            textView.frame = bounds
            textView.updateLayout(size: bounds.size, textHeight: textView.height(for: bounds.width), transition: .immediate)
            onWidthChange?(bounds.width)
        }
    }

    private final class AddMessageInputControl: LoomNativeControl {
        struct Metrics: Equatable {
            let textHeight: CGFloat
            let rowHeight: CGFloat
        }

        let view: NSView
        private let host: AddMessageTextHostView
        private let textView: UITextView
        private var textWidth: CGFloat
        private let rowHeight: CGFloat
        private let onUpdate: (Updated_ChatTextInputState, Metrics) -> Void
        private var focusAttempts = 0

        init(
            context: any AccountContextProtocol,
            initialText: Updated_ChatTextInputState,
            onUpdate: @escaping (Updated_ChatTextInputState, Metrics) -> Void,
            onSend: @escaping () -> Void
        ) {
            let textView = UITextView(frame: NSMakeRect(0, 0, 100, 22))
            textView.context = context
            textView.interactions.min_height = InputMetrics.minimumTextHeight
            textView.interactions.max_height = InputMetrics.maximumTextHeight
            textView.placeholder = L.starGift.addMessageInputPlaceholder
            let inputTheme = theme.inputTheme
            let inputAccent = NSColor(0xebf5ff)
            textView.inputTheme = .init(
                quote: inputTheme.quote,
                indicatorColor: inputAccent,
                backgroundColor: .clear,
                selectingColor: NSColor(0x17456b),
                textColor: .white,
                accentColor: inputAccent,
                grayTextColor: .white,
                fontSize: inputTheme.fontSize
            )
            let host = AddMessageTextHostView(textView: textView)
            self.textView = textView
            self.host = host
            self.view = host
            self.textWidth = InputMetrics.textWidth
            self.rowHeight = max(textView.height(for: 1000) + InputMetrics.capsulePadding, InputMetrics.minimumCapsuleHeight)
            self.onUpdate = onUpdate
            host.onWidthChange = { [weak self] width in
                self?.laidOut(width: width)
            }

            textView.interactions.processEnter = { event in
                if FastSettings.checkSendingAbility(for: event) {
                    onSend()
                }
                return true
            }
            textView.interactions.inputDidUpdate = { [weak self] state in
                guard let self else { return }
                var state = state
                if state.inputText.string.contains("\n") {
                    let sanitized = NSMutableAttributedString(attributedString: state.inputText)
                    sanitized.mutableString.replaceOccurrences(of: "\n", with: " ", options: [], range: NSMakeRange(0, sanitized.length))
                    state.inputText = sanitized
                    self.textView.interactions.update { _ in state }
                }
                self.notify(state)
            }
            if !initialText.inputText.string.isEmpty {
                textView.interactions.update { _ in initialText }
            }
        }

        var metrics: Metrics {
            let height = textView.height(for: textWidth)
            return Metrics(
                textHeight: min(max(height, textView.min_height), textView.max_height),
                rowHeight: rowHeight
            )
        }

        private func laidOut(width: CGFloat) {
            guard width > 0, abs(width - textWidth) > 0.5 else { return }
            textWidth = width
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.notify(self.textView.inputTextState)
            }
        }

        func insert(_ text: NSAttributedString) {
            let state = textView.interactions.insertText(text)
            textView.interactions.update { _ in state }
            textView.makeFirstResponder()
            notify(state)
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {
            host.needsLayout = true
            focusOnFirstAppearance()
        }

        private func notify(_ state: Updated_ChatTextInputState) {
            onUpdate(state, metrics)
        }

        private func focusOnFirstAppearance() {
            guard focusAttempts >= 0 else { return }
            if let window = host.window {
                focusAttempts = -1
                _ = window.makeFirstResponder(textView.inputView)
            } else if focusAttempts < 10 {
                focusAttempts += 1
                DispatchQueue.main.async { [weak self] in
                    self?.focusOnFirstAppearance()
                }
            }
        }
    }
}

final class StarGiftAddMessageHeaderText {
    let registry = LoomHostText()
    private var captions: [String: (text: NSAttributedString, record: Value)] = [:]

    func record(id: String, text: String, color: NSColor, font: NSFont) -> Value {
        let attributed = NSAttributedString(string: text, attributes: [.foregroundColor: color, .font: font])
        if let cached = captions[id], cached.text.isEqual(to: attributed) { return cached.record }
        guard let layout = TextSystem.shapeAttributedText(attributed, maxWidth: 200, alignment: .center) else {
            registry.unregister(id)
            captions[id] = (attributed, .null)
            return .null
        }
        let generation = registry.register(id, layout.withFixedColors())
        let value: Value = .record([
            "width": .double(layout.size.width),
            "height": .double(layout.size.height),
            "spans": .list([.record(["text": .string(text), "host": .string(id), "gen": .int(Int(generation))])]),
        ])
        captions[id] = (attributed, value)
        return value
    }
}
