import Cocoa
import ColorPalette
import CoreText
import Localization
import Postbox
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

struct ChatCompactCallCard {
    enum Kind {
        case phone(isVideo: Bool)
        case conference(ended: Bool)
    }

    static let textX: CGFloat = 46
    static let height: CGFloat = 36

    let message: Message
    let kind: Kind
    let title: ChatHostSelectableText
    let subtitle: ChatHostSelectableText
    let button: CGImage
    let arrow: CGImage
    let subtitleWidth: CGFloat

    static func handles(_ message: Message) -> Bool {
        guard message.media.count == 1, let action = message.media.first as? TelegramMediaAction else { return false }
        switch action.action {
        case .phoneCall, .conferenceCall:
            return true
        default:
            return false
        }
    }

    static func make(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool) -> Self? {
        guard let action = message.media.first as? TelegramMediaAction else { return nil }
        let context = interaction.interactionContext
        let outgoing = !message.flags.contains(.Incoming)
        let textColor = presentation.chat.textColor(isIncoming, isBubbled)
        let grayColor = presentation.chat.grayText(isIncoming, isBubbled)
        let kind: Kind
        let titleText: String
        let subtitleText: String
        let failed: Bool
        switch action.action {
        case let .phoneCall(_, _, duration, isVideo):
            kind = .phone(isVideo: isVideo)
            titleText = outgoing ? (isVideo ? L.chat.videoCallOutgoing : L.chat.callOutgoing) : (isVideo ? L.chat.videoCallIncoming : L.chat.callIncoming)
            if let duration, duration > 0 {
                subtitleText = String.stringForShortCallDurationSeconds(for: duration)
                failed = false
            } else {
                subtitleText = outgoing ? L.chat.serviceCallCancelled : L.chat.serviceCallMissed
                failed = true
            }
        case let .conferenceCall(call):
            #if DEBUG
            let missedTimeout: Int32 = 5
            #else
            let missedTimeout: Int32 = 30
            #endif
            let now = context.timestamp
            if call.flags.contains(.isMissed) {
                titleText = L.chat.serviceDeclinedGroupCall
            } else if message.timestamp < now - missedTimeout {
                titleText = L.chat.serviceMissedGroupCall
            } else if call.duration != nil {
                titleText = L.chat.serviceCancelledGroupCall
            } else {
                titleText = isIncoming ? L.chat.serviceIncomingGroupCall : L.chat.serviceOutgoingGroupCall
            }
            var subtitle = outgoing ? L.chat.callOutgoing : L.chat.callIncoming
            if let duration = call.duration {
                subtitle += ", " + String.stringForShortCallDurationSeconds(for: duration)
            }
            subtitleText = subtitle
            kind = .conference(ended: call.duration != nil)
            failed = false
        default:
            return nil
        }
        let colors = presentation.colors
        let isVideoCall: Bool
        if case let .phone(isVideo) = kind { isVideoCall = isVideo } else { isVideoCall = false }
        let buttonColor = isBubbled ? (isIncoming ? colors.textBubble_incoming : colors.textBubble_outgoing) : colors.accentIcon
        let buttonName = isVideoCall ? "Icon_VideoCall" : (isBubbled ? "Icon_callNavigationHeader" : "Icon_MessageCall")
        let arrowStyle = Self.arrowStyle(outgoing: outgoing, failed: failed, bubbled: isBubbled, incoming: isIncoming, colors: colors)
        guard let button = Self.icon(buttonName, color: buttonColor), let arrow = Self.icon(arrowStyle.name, color: arrowStyle.color) else { return nil }
        let titleString = NSAttributedString.initialize(string: titleText, color: textColor, font: .medium(.text))
        let subtitleString = NSAttributedString.initialize(string: subtitleText, color: grayColor, font: .normal(.text))
        guard let title = line(titleString), let subtitle = line(subtitleString), let subtitleLine = subtitle.host.lines.last else { return nil }
        return Self(message: message, kind: kind, title: title, subtitle: subtitle, button: button, arrow: arrow,
                    subtitleWidth: CGFloat(CTLineGetTypographicBounds(subtitleLine, nil, nil, nil)) + arrow.backingSize.width + 4)
    }

    static func arrowStyle(outgoing: Bool, failed: Bool, bubbled: Bool, incoming: Bool, colors: ColorPalette) -> (name: String, color: NSColor) {
        if failed {
            return (outgoing ? "Icon_MessageCallOutgoing" : "Icon_MessageCallIncoming",
                    bubbled ? (incoming ? colors.redBubble_incoming : colors.redBubble_outgoing) : colors.redUI)
        }
        return ("Icon_MessageCallOutgoing", bubbled ? colors.greenBubble_outgoing : colors.greenUI)
    }

    static func arrowY(containerHeight: CGFloat, arrowHeight: CGFloat) -> CGFloat {
        containerHeight - 4 - arrowHeight
    }

    private static func icon(_ name: String, color: NSColor) -> CGImage? {
        NSImage(named: name)?.precomposed(color)
    }

    fileprivate static func line(_ string: NSAttributedString, maxWidth: CGFloat = 10_000) -> ChatHostSelectableText? {
        guard let host = ChatCompactTextLayout.body(string, maxWidth: maxWidth, maxLines: 1), host.lines.count == 1 else { return nil }
        return ChatHostSelectableText(host: host, string: string, interactions: TextViewInteractions(), mayItems: false)
    }

    func contentSize(blockWidth: CGFloat) -> CGSize? {
        guard blockWidth > Self.textX + arrow.backingSize.width + 4 else { return nil }
        return CGSize(width: min(blockWidth, max(title.layoutSize.width, subtitleWidth) + Self.textX), height: Self.height)
    }

    var canCall: Bool {
        switch kind {
        case .phone: return true
        case let .conference(ended): return !ended
        }
    }

    func call(context: any AccountContextProtocol) -> Disposable? {
        switch kind {
        case let .phone(isVideo):
            return ChatNavigationHooks.shared.startPhoneCall(context, message.id.peerId, isVideo)
        case .conference(ended: true):
            return nil
        case .conference(ended: false):
            let messageId = message.id
            let join = MetaDisposable()
            let invitation = showModalProgress(signal: context.engine.peers.joinCallInvitationInformation(messageId: messageId), for: context.window)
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
                            showModalText(for: context.window, text: L.unscoped.unknownError)
                        }
                    }))
                }, error: { error in
                    let text: String
                    switch error {
                    case .flood: text = L.login.floodWait
                    case .generic: text = L.unscoped.unknownError
                    case .doesNotExist: text = L.groupCall.inviteNotAvailable
                    }
                    showModalText(for: context.window, text: text)
                })
            let request = DisposableSet()
            request.add(invitation)
            request.add(join)
            return request
        }
    }
}

enum ChatLoomDrawnCall {
    static func draw(_ card: ChatCompactCallCard, size: CGSize, chrome: inout ChatLoomDrawnChrome) -> ChatLoomTextBubble? {
        let origin = chrome.content.origin
        let container = CGRect(origin: origin, size: size)
        guard ChatLoomDrawnChrome.valid(container) else { return nil }
        let buttonSize = card.button.backingSize
        let button = CGRect(x: origin.x, y: origin.y + floor((size.height - buttonSize.height) / 2), width: buttonSize.width, height: buttonSize.height)
        guard chrome.mark(card.button, frame: button) else { return nil }
        let textX = origin.x + ChatCompactCallCard.textX
        let arrowSize = card.arrow.backingSize
        let titleWidth = size.width - ChatCompactCallCard.textX
        let subtitleWidth = titleWidth - arrowSize.width - 4
        let title = card.title.layoutSize.width <= titleWidth ? card.title : ChatCompactCallCard.line(card.title.attributedString, maxWidth: titleWidth)
        let subtitle = card.subtitle.layoutSize.width <= subtitleWidth ? card.subtitle : ChatCompactCallCard.line(card.subtitle.attributedString, maxWidth: subtitleWidth)
        guard let title, let subtitle, let body = chrome.body(title, at: CGPoint(x: textX, y: origin.y)) else { return nil }
        let subtitleY = origin.y + title.layoutSize.height + 3
        let arrowFrame = CGRect(x: textX, y: origin.y + ChatCompactCallCard.arrowY(containerHeight: size.height, arrowHeight: arrowSize.height), width: arrowSize.width, height: arrowSize.height)
        guard chrome.mark(card.arrow, frame: arrowFrame) else { return nil }
        guard let subtitleFrame = chrome.add("cs", subtitle, at: CGPoint(x: arrowFrame.maxX + 4, y: subtitleY)) else { return nil }
        chrome.text(subtitle, frame: subtitleFrame, selectable: false)
        if card.canCall {
            chrome.anchor("call", container)
        }
        return chrome.bubble(body: body, bodyRole: .other, bodySelectable: false)
    }
}
