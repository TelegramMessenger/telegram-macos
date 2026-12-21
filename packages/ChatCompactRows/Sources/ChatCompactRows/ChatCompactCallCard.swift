import InputDataUI
import Cocoa
import ChatCore
import ChatDrawnRows
import ColorPalette
import CoreText
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import LoomAppKit
import ChatModeTypes

public struct ChatCompactCallCard {
    public enum Kind {
        case phone(isVideo: Bool)
        case conference(ended: Bool)
    }

    private static let document = ChatPresentationDocument("chat.call.presentation", bundle: .module)
    private static let metrics: LoomRecord = {
        guard case let .record(record)? = document.value("metrics", [], slot: "layout") else { return LoomRecord() }
        return record
    }()
    public static let textX = dimension("textX")
    public static let height = dimension("height")
    fileprivate static let arrowGap = dimension("arrowGap")
    fileprivate static let lineGap = dimension("lineGap")

    private static func dimension(_ name: String) -> CGFloat {
        CGFloat(metrics[name]?.asDouble ?? 0)
    }

    public let message: Message
    public let kind: Kind
    fileprivate let titleSource: ChatTextSpans
    fileprivate let subtitleSource: ChatTextSpans
    public let title: ChatHostSelectableText
    public let subtitle: ChatHostSelectableText
    public let button: CGImage
    public let arrow: CGImage
    public let subtitleWidth: CGFloat
    public let canCall: Bool

    public static func handles(_ message: Message) -> Bool {
        guard message.media.count == 1, let action = message.media.first as? TelegramMediaAction else { return false }
        switch action.action {
        case .phoneCall, .conferenceCall:
            return true
        default:
            return false
        }
    }

    public static func make(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool) -> Self? {
        guard let action = message.media.first as? TelegramMediaAction else { return nil }
        let kind: Kind
        let duration: Int32?
        var facts: [String: Value] = [
            "outgoing": .bool(!message.flags.contains(.Incoming)),
            "incoming": .bool(isIncoming),
            "bubbled": .bool(isBubbled)
        ]
        switch action.action {
        case let .phoneCall(_, _, seconds, isVideo):
            kind = .phone(isVideo: isVideo)
            duration = seconds
            facts["video"] = .bool(isVideo)
        case let .conferenceCall(call):
            duration = call.duration
            kind = .conference(ended: duration != nil)
            facts["group"] = .bool(true)
            facts["missed"] = .bool(call.flags.contains(.isMissed))
            facts["timestamp"] = .int(Int(message.timestamp))
            facts["now"] = .int(Int(interaction.interactionContext.timestamp))
            #if DEBUG
            facts["missedTimeout"] = .int(5)
            #else
            facts["missedTimeout"] = .int(30)
            #endif
        default:
            return nil
        }
        facts["duration"] = duration.map { .int(Int($0)) } ?? .null
        guard case let .record(plan)? = document.value("present", [.record(facts)], slot: "plan"),
              let button = image(plan["button"], colors: presentation.colors),
              let arrow = image(plan["arrow"], colors: presentation.colors) else { return nil }
        let palette = presentation.chat.bubble(isIncoming, isBubbled)
        guard let titleSource = ChatTextSpans(plan: plan["titleSpans"], color: palette.text),
              let subtitleSource = ChatTextSpans(plan: plan["subtitleSpans"], color: palette.grayText),
              let title = ChatHostSelectableText(titleSource, width: 10_000, lines: 1),
              let subtitle = ChatHostSelectableText(subtitleSource, width: 10_000, lines: 1),
              let subtitleLine = subtitle.host.lines.last else { return nil }
        return Self(message: message, kind: kind, titleSource: titleSource, subtitleSource: subtitleSource,
                    title: title, subtitle: subtitle, button: button, arrow: arrow,
                    subtitleWidth: CGFloat(CTLineGetTypographicBounds(subtitleLine, nil, nil, nil)) + arrow.backingSize.width + arrowGap,
                    canCall: plan["canCall"]?.isTruthy == true)
    }

    public static func arrowY(containerHeight: CGFloat, arrowHeight: CGFloat) -> CGFloat {
        containerHeight - dimension("arrowBottom") - arrowHeight
    }

    private static func artwork(_ value: Value?, colors: ColorPalette) -> (name: String, color: NSColor)? {
        guard case let .record(descriptor)? = value, let name = descriptor["icon"]?.asString else { return nil }
        let color: NSColor
        switch descriptor["color"]?.asString {
        case "textBubbleIncoming": color = colors.textBubble_incoming
        case "textBubbleOutgoing": color = colors.textBubble_outgoing
        case "accentIcon": color = colors.accentIcon
        case "redBubbleIncoming": color = colors.redBubble_incoming
        case "redBubbleOutgoing": color = colors.redBubble_outgoing
        case "redUI": color = colors.redUI
        case "greenBubbleOutgoing": color = colors.greenBubble_outgoing
        case "greenUI": color = colors.greenUI
        default: return nil
        }
        return (name, color)
    }

    private static func image(_ value: Value?, colors: ColorPalette) -> CGImage? {
        guard let artwork = artwork(value, colors: colors) else { return nil }
        return TelegramVectorIcons.named(artwork.name)?.precomposed(artwork.color)
    }

    public func contentSize(blockWidth: CGFloat) -> CGSize? {
        guard blockWidth > Self.textX + arrow.backingSize.width + Self.arrowGap else { return nil }
        return CGSize(width: min(blockWidth, max(title.layoutSize.width, subtitleWidth) + Self.textX), height: Self.height)
    }

    public func call(context: any AccountContextProtocol, progress: LoomSpinnerBinding? = nil) -> Disposable? {
        switch kind {
        case let .phone(isVideo):
            return ChatNavigationHooks.shared.startPhoneCall(context, message.id.peerId, isVideo)
        case .conference(ended: true):
            return nil
        case .conference(ended: false):
            let messageId = message.id
            let join = MetaDisposable()
            let invitation = withLoomSpinner(context.engine.peers.joinCallInvitationInformation(messageId: messageId), progress: progress ?? LoomSpinnerBinding.current, window: context.window)
                .startStandalone(next: { info in
                    let initialInfo = GroupCallInfo(id: info.id, accessHash: info.accessHash, participantCount: info.totalMemberCount, streamDcId: nil,
                                                    title: nil, scheduleTimestamp: nil, subscribedToScheduled: false, recordingStartTimestamp: nil,
                                                    sortAscending: false, defaultParticipantsAreMuted: nil, messagesAreEnabled: nil, isVideoEnabled: false,
                                                    unmutedVideoLimit: 0, isStream: false, isCreator: false, defaultSendAs: context.peerId)
                    join.set(ChatNavigationHooks.shared.requestConferenceCall(context, initialInfo, .message(id: messageId)).start(next: { result in
                        switch result {
                        case let .success(callContext), let .samePeer(callContext):
                            ChatNavigationHooks.shared.applyGroupCallResult(context.sharedContext, callContext)
                        case .fail:
                            LoomAppUI.toast(L.unscoped.unknownError, for: context.window)
                        }
                    }))
                }, error: { error in
                    let text: String
                    switch error {
                    case .flood: text = L.login.floodWait
                    case .generic: text = L.unscoped.unknownError
                    case .doesNotExist: text = L.groupCall.inviteNotAvailable
                    }
                    LoomAppUI.toast(text, for: context.window)
                })
            let request = DisposableSet()
            request.add(invitation)
            request.add(join)
            return request
        }
    }
}

public enum ChatLoomDrawnCall {
    public static func draw(_ card: ChatCompactCallCard, size: CGSize, chrome: inout ChatLoomDrawnChrome) -> ChatLoomTextBubble? {
        let origin = chrome.content.origin
        let container = CGRect(origin: origin, size: size)
        guard ChatLoomDrawnChrome.valid(container) else { return nil }
        let buttonSize = card.button.backingSize
        let button = CGRect(x: origin.x, y: origin.y + floor((size.height - buttonSize.height) / 2), width: buttonSize.width, height: buttonSize.height)
        guard chrome.mark(card.button, frame: button) else { return nil }
        let textX = origin.x + ChatCompactCallCard.textX
        let arrowSize = card.arrow.backingSize
        let titleWidth = size.width - ChatCompactCallCard.textX
        let subtitleWidth = titleWidth - arrowSize.width - ChatCompactCallCard.arrowGap
        let title = card.title.layoutSize.width <= titleWidth ? card.title : ChatHostSelectableText(card.titleSource, width: titleWidth, lines: 1)
        let subtitle = card.subtitle.layoutSize.width <= subtitleWidth ? card.subtitle : ChatHostSelectableText(card.subtitleSource, width: subtitleWidth, lines: 1)
        guard let title, let subtitle, let body = chrome.body(title, at: CGPoint(x: textX, y: origin.y)) else { return nil }
        let subtitleY = origin.y + title.layoutSize.height + ChatCompactCallCard.lineGap
        let arrowFrame = CGRect(x: textX, y: origin.y + ChatCompactCallCard.arrowY(containerHeight: size.height, arrowHeight: arrowSize.height), width: arrowSize.width, height: arrowSize.height)
        guard chrome.mark(card.arrow, frame: arrowFrame) else { return nil }
        guard let subtitleFrame = chrome.add("cs", subtitle, at: CGPoint(x: arrowFrame.maxX + ChatCompactCallCard.arrowGap, y: subtitleY)) else { return nil }
        chrome.text(subtitle, frame: subtitleFrame, selectable: false)
        if card.canCall {
            chrome.anchor("call", container)
        }
        return chrome.bubble(body: body, bodyRole: .other, bodySelectable: false)
    }
}
