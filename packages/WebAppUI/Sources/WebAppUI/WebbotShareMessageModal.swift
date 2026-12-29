import PlatformServices
import AppAnalytics
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import MiniAppSecurity
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

final class WebbotShareMessage: LoomScreenLibrary {
    private let context: any AccountContextProtocol, bot: EnginePeer, message: PreparedInlineMessage, origin: AnalyticsContext, journey: AnalyticsPreparedShareJourney?
    private weak var window: PlatformWindow?
    private let action = PreparedSharePreviewAction()
    private weak var child: LoomScreenModal?
    private(set) var failure = MiniAppAnswer.ShareFailure.declined

    init(context: any AccountContextProtocol, bot: EnginePeer, message: PreparedInlineMessage, window: PlatformWindow, origin: AnalyticsContext, journey: AnalyticsPreparedShareJourney?) {
        (self.context, self.bot, self.message, self.window, self.journey) = (context, bot, message, window, journey)
        self.origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin).restricting(peerId: bot.id).restricting(peerId: message.botId)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let preview = WebbotShareMessagePreviewMedia(context: context, message: WebbotShareMessagePreviewMedia.previewMessage(context: context, bot: bot, result: message.result), analyticsContext: origin)
        screen.state["preview"] = .record(LoomPeerRecord.name(bot))
        (screen.media, screen.mediaMeasure) = (preview.media, preview.measure)
    }

    func attach(_ screen: LoomScreenController) {
        screen.analyticsContext = origin
        let picked: (Bool) -> Void = { [weak screen] in _ = screen?.handle("picked", [.bool($0)]) }
        screen.onPublish = { [weak self] value in
            switch value.asString {
            case "pick":
                if let self, let window { open(window: window, completion: picked) } else { self?.journey?.discard(); picked(false) }
            case "cancel": self?.cancel()
            default: break
            }
        }
        screen.onClose = { [weak screen] in _ = screen?.handle("close") }
    }

    private func open(window: PlatformWindow, completion: @escaping (Bool) -> Void) {
        guard let attempt = action.begin() else { return }
        journey?.pickerOpened()
        let source = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin).restricting(peerId: message.botId)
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
            if result != .accepted, result != .cancelled { self.failure = .notSent }
            completion(result == .accepted)
        }
        guard let picker = LoomScreens.modal("share.modal", context: context, native: ["prepared": message, "analyticsContext": source, "preparedResult": observed]) else {
            journey?.discard()
            if action.cancel() { completion(false) }
            return
        }
        guard action.isCurrent(attempt) else { return }
        picker.analyticsContext = source
        child = picker
        LoomScreens.present(picker, for: window)
    }

    private func cancel() {
        if action.cancel() { journey?.cancelPreview() }
        child?.close(); child = nil
    }

    deinit {
        journey?.discard(); _ = action.cancel(); child?.close()
    }
}

private final class WebbotShareMessagePreviewMedia: LoomSlotControl {
    static func previewMessage(context: any AccountContextProtocol, bot: EnginePeer, result: ChatContextResult) -> EngineMessage {
        var text = ""
        var textAttributes: EngineMessage.Attribute?
        var media: [EngineMedia] = []

        switch result.message {
        case let .auto(value, attributes, _):
            text = value; textAttributes = attributes
            switch result {
            case let .internalReference(ref): media = [ref.file.map(EngineMedia.file) ?? ref.image.map(EngineMedia.image)].compactMap { $0 }
            case let .externalReference(ref): media = ref.content.map { [.webFile($0)] } ?? []
            }
        case let .text(value, entities, richText, _, _, _):
            text = value; textAttributes = (richText as EngineMessage.Attribute?) ?? entities
        case let .webpage(value, entities, url, _, _):
            text = value.isEmpty ? url : value; textAttributes = entities
        case let .contact(contact, _): media = [.contact(contact)]
        case let .mapLocation(map, _): media = [.geo(map)]
        case let .invoice(invoice, _): media = [.invoice(invoice)]
        case let .widget(widget, caption, attributes, _):
            text = caption; textAttributes = attributes; media = [.widget(widget)]
        }

        var attributes: [EngineMessage.Attribute] = [InlineBotMessageAttribute(peerId: bot.id, title: bot.displayTitle)]
        if let textAttributes { attributes.append(textAttributes) }
        return EngineMessage(stableId: 0, stableVersion: 0, id: EngineMessage.Id(peerId: bot.id, namespace: 0, id: 1), globallyUniqueId: 0, groupingKey: 0, groupInfo: nil, threadId: nil, timestamp: context.timestamp, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: bot, text: text, attributes: attributes, media: media, peers: [bot.id: bot], associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private static let source = "prepared-share:message"
    private let context: any AccountContextProtocol
    private let message: EngineMessage
    private var host: (any BrowserSharePreviewHost)!
    private let analyticsContext: AnalyticsContext?
    private var preview: (any BrowserSharePreviewMessage)?
    private var measuredWidth: CGFloat?
    private var presentation: TelegramPresentationTheme?

    init(context: any AccountContextProtocol, message: EngineMessage, analyticsContext: AnalyticsContext? = nil) {
        self.context = context
        self.message = message
        self.analyticsContext = analyticsContext
    }

    var nativeHost: LoomHost { host.control.view }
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
        let preview = BrowserHooks.makeSharePreviewMessage(CGSize(width: width, height: 0), context, message) { [weak self] in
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

    func updateSlot(_ slot: any LoomMediaSlot, theme: LoomTheme, animated: Bool) { _ = mount(width: slot.frame.width) }

    func frame(for rect: CGRect) -> CGRect { host.frame(for: rect) }
}
