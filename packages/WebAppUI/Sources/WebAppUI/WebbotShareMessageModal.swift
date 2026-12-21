import AppAnalytics
import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomAppKit

extension WebAppLoomScreens {
    static func shareMessage(_ environment: LoomUIEnvironment, _ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard let context = args.context, let bot: EnginePeer = args.native("bot"), let preparedMessage: PreparedInlineMessage = args.native("prepared"), let window: Window = args.native("window") else { return nil }
        let analyticsContext: AnalyticsContext? = args.native("analyticsContext"), analyticsJourney: AnalyticsPreparedShareJourney? = args.native("journey")
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: bot.id).restricting(peerId: preparedMessage.botId)
        let message = WebbotShareMessagePreviewMedia.previewMessage(context: context, bot: bot, result: preparedMessage.result)
        let preview = WebbotShareMessagePreviewMedia(context: context, message: message, analyticsContext: origin)
        let picker = WebbotShareMessagePicker(origin: origin, journey: analyticsJourney)
        return LoomScreenConfiguration(state: ["preview": .record(LoomPeerRecord.name(bot))], media: preview.media, mediaMeasure: preview.measure, modal: { [weak window] screen, interactions, size in
                screen.analyticsContext = origin
                let modal = LoomScreenModal(screen, modalInteractions: interactions, size: size)
                modal.analyticsContext = origin
                screen.onPublish = { [weak screen, weak window] value in
                    switch value.asString {
                    case "pick":
                        guard let window else {
                            analyticsJourney?.discard()
                            _ = screen?.handle("picked", [.bool(false)])
                            return
                        }
                        picker.open(context: context, preparedMessage: preparedMessage, window: window) { [weak screen] accepted in
                            _ = screen?.handle("picked", [.bool(accepted)])
                        }
                    case "cancel":
                        picker.cancel()
                    default:
                        break
                    }
                }
                screen.onClose = { [weak screen] in _ = screen?.handle("close") }
                return modal
            })
    }
}

private final class WebbotShareMessagePicker {
    private let origin: AnalyticsContext
    private let journey: AnalyticsPreparedShareJourney?
    private let action = PreparedSharePreviewAction()
    private weak var child: LoomScreenModal?

    init(origin: AnalyticsContext, journey: AnalyticsPreparedShareJourney?) {
        self.origin = origin; self.journey = journey
    }

    func open(context: any AccountContextProtocol, preparedMessage: PreparedInlineMessage, window: Window, completion: @escaping (Bool) -> Void) {
        guard let attempt = action.begin() else { return }
        journey?.pickerOpened()
        let source = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin).restricting(peerId: preparedMessage.botId)
        let lifetime = source.beginPresentation()
        let observed: (String) -> Void = { [weak self] value in
            defer { withExtendedLifetime(lifetime) {} }
            let delivery = source.beginPresentation()
            defer { delivery.end() }
            let result = BrowserPreparedShareResult(rawValue: value) ?? .unknown
            guard let self, self.action.finish(attempt) else { return }
            let mapped: AnalyticsPreparedShareJourney.PickerResult = switch result {
            case .accepted: .accepted
            case .partiallyAccepted: .partiallyAccepted
            case .rejected: .rejected
            case .unknown: .unknown
            case .cancelled: .cancelled
            case .notAccepted: .notAccepted
            }
            self.journey?.pickerFinished(result: mapped)
            completion(result == .accepted)
        }
        guard let picker = LoomScreens.modal("share.modal", context: context, native: ["prepared": preparedMessage, "analyticsContext": source, "preparedResult": observed]) else {
            journey?.discard()
            if action.cancel() { completion(false) }
            return
        }
        guard action.isCurrent(attempt) else { return }
        picker.analyticsContext = source
        child = picker
        LoomScreens.present(picker, for: window)
    }

    func cancel() {
        if action.cancel() { journey?.cancelPreview() }
        child?.close(); child = nil
    }

    deinit {
        journey?.discard(); _ = action.cancel(); child?.close()
    }
}

private final class WebbotShareMessagePreviewMedia: LoomNativeControl {
    static func previewMessage(context: any AccountContextProtocol, bot: EnginePeer, result: ChatContextResult) -> Message {
        var text = ""
        var textAttributes: MessageAttribute?
        var media: [Media] = []

        switch result.message {
        case let .auto(value, attributes, _):
            text = value; textAttributes = attributes
            switch result {
            case let .internalReference(ref): media = [(ref.file as Media?) ?? ref.image].compactMap { $0 }
            case let .externalReference(ref): media = ref.content.map { [$0] } ?? []
            }
        case let .text(value, entities, richText, _, _, _):
            text = value; textAttributes = (richText as MessageAttribute?) ?? entities
        case let .webpage(value, entities, url, _, _):
            text = value.isEmpty ? url : value; textAttributes = entities
        case let .contact(contact, _): media = [contact]
        case let .mapLocation(map, _): media = [map]
        case let .invoice(invoice, _): media = [invoice]
        case let .widget(widget, caption, attributes, _):
            text = caption; textAttributes = attributes; media = [widget]
        }

        let peer = bot._asPeer()
        var attributes: [MessageAttribute] = [InlineBotMessageAttribute(peerId: bot.id, title: peer.displayTitle)]
        if let textAttributes { attributes.append(textAttributes) }
        return Message(stableId: 0, stableVersion: 0, id: MessageId(peerId: bot.id, namespace: 0, id: 1), globallyUniqueId: 0, groupingKey: 0, groupInfo: nil, threadId: nil, timestamp: context.timestamp, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: text, attributes: attributes, media: media, peers: SimpleDictionary([bot.id: peer]), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private static let source = "prepared-share:message"
    private let context: any AccountContextProtocol
    private let message: Message
    private var host: (any BrowserSharePreviewHost)!
    private let analyticsContext: AnalyticsContext?
    private var preview: (any BrowserSharePreviewMessage)?
    private var measuredWidth: CGFloat?
    private var presentation: TelegramPresentationTheme?

    init(context: any AccountContextProtocol, message: Message, analyticsContext: AnalyticsContext? = nil) {
        self.context = context
        self.message = message
        self.analyticsContext = analyticsContext
    }

    var view: NSView { host.control.view }
    var hitPolicy: LoomNativeHitPolicy { message.media.first is TelegramMediaWidget ? .none : .view }

    var media: LoomNativeControlFactory {
        return { element, _ in element.style.image == Self.source && self.mount(width: element.frame.width) ? self : nil }
    }

    var measure: LoomNativeControlMeasure {
        return { element, width in
            guard element.style.image == Self.source, width > 0, width.isFinite else { return nil }
            let preview = self.sizedPreview(width: width)
            return CGSize(width: width, height: preview.height)
        }
    }

    private func sizedPreview(width: CGFloat) -> any BrowserSharePreviewMessage {
        if let preview, presentation === theme {
            if measuredWidth != width {
                measuredWidth = width
                preview.makeSize(width)
            }
            return preview
        }
        let delivery = analyticsContext?.beginPresentation()
        defer { delivery?.end() }
        let preview = BrowserHooks.shared.makeSharePreviewMessage(CGSize(width: width, height: 0), context, message) { [weak self] in
            (self?.host?.control.view.superview as? LoomView)?.invalidateMedia { $0 == Self.source }
        }
        self.preview = preview
        presentation = theme
        measuredWidth = width
        preview.makeSize(width)
        return preview
    }

    private func mount(width: CGFloat) -> Bool {
        if width > 0 { host = sizedPreview(width: width).mount(width: width, replacing: host) ?? host }
        return host != nil
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) { _ = mount(width: element.frame.width) }

    func frame(for rect: CGRect) -> CGRect { host.frame(for: rect) }
}
