import ChatCore
import ChatDrawnRows
import TelegramMedia
import ColorPalette
import FoundationUtils
import InlineStickerLayer
import InputDataUI
import Foundation; import InputTextView
import LoomCore
import LoomUI
import Localization
import Postbox
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import Colors

struct ChatLoomPollOption {
    let identifier: Data
    let nameText: ChatDrawnSelectableText
    let nameShimmer: LoomPixelImage?
    let percent: Float?
    let realPercent: Float
    let isSelected: Bool
    let isIncoming: Bool
    let isBubbled: Bool
    let isLoading: Bool
    let isCorrect: Bool?
    let isQuiz: Bool
    let isMultipleSelected: Bool
    let isMultipleChoice: Bool
    let recentVoters: [PeerId]
    let voteCountText: ChatDrawnSelectableText?
    let media: Media?
    let anyOptionHasMedia: Bool
    let hideResults: Bool
    let contentHeight: CGFloat
    let leftOptionInset: CGFloat
    let percentImage: LoomPixelImage?
    let presentation: TelegramPresentationTheme
}

extension ChatLoomDrawnPoll {
    static let avatarKind = "pollAvatar"
    static let optionInset: CGFloat = 13
    static var progressHeight: CGFloat { ChatHistoryMetrics.current.pollBarHeight }
    static var avatarSize: CGFloat { ChatHistoryMetrics.current.pollVoterSize }
    static var avatarSpacing: CGFloat { ChatHistoryMetrics.current.pollVoterStep }
    static let avatarLimit = 3
    static let timeKind = "pollTime"
    static let resultsInID = "pollTime"
    static let addOptionFallbackHeight: CGFloat = 33
    static let resultsInHeight: CGFloat = 16
    static let actionPadding = NSMakeSize(10, 4)

    struct ActionStyle {
        let text: TelegramTextLayout
        let size: NSSize
    }

    private static let addOptionIcons = ChatLoomDrawnCache<String, LoomPixelImage>(limit: 16)
    private static let addOptionLabels = ChatLoomDrawnCache<String, TelegramTextLayout>(limit: 32)
    private static let actionLayouts = ChatLoomDrawnCache<String, TelegramTextLayout>(limit: 32)

    static func addOptionIcon(_ color: PlatformColor) -> LoomPixelImage {
        addOptionIcons.value("\(color.argb)|\(System.backingScale)") { TelegramThemeHooks.shared.image(.menuAdd).precomposed(color) }
    }

    static func addOptionLabel(_ color: PlatformColor, width: CGFloat) -> TelegramTextLayout {
        let text = L.chatPoll.addOption
        return addOptionLabels.value("\(text)|\(color.argb)|\(width)|\(System.backingScale)") {
            TelegramTextLayout(LoomCoreTextBackend.Label(text, font: .normal(.text), color: color.cgColor), width: width, lineLimit: 1)
        }
    }

    static func actionStyle(_ text: String, color: PlatformColor) -> ActionStyle {
        let label = actionLayouts.value("\(text)|\(color.argb)|\(System.backingScale)") {
            TelegramTextLayout(LoomCoreTextBackend.Label(text, font: .normal(.text), color: color.cgColor), lineLimit: 1, alignment: .center)
        }
        let size = NSMakeSize(label.layoutSize.width + actionPadding.width, label.layoutSize.height + actionPadding.height)
        return ActionStyle(text: label, size: size)
    }

    static func avatarStackWidth(_ count: Int) -> CGFloat {
        avatarSpacing * CGFloat(count) + 2
    }

    static func addAvatars(_ peers: [Peer], at origin: CGPoint, id: String, message: Message, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let shown = Array(peers.prefix(avatarLimit))
        for index in shown.indices.reversed() {
            let peer = shown[index]
            let rect = CGRect(x: origin.x + avatarSpacing * CGFloat(index), y: origin.y, width: avatarSize, height: avatarSize)
            let name = ChatLoomDrawnRichImages.avatar(peer, token: ChatLoomDrawnRichImages.token("poll", message, peer), font: .avatar(8.0))
            var element = ChatLoomDrawnElement.source("\(id).a\(index)", name, rect, mode: "stretch")
            if index > 0 {
                element.custom = avatarKind
            }
            guard chrome.element(element) else { return false }
        }
        return true
    }

    static let popKind = "pollPop"
    static let optionKind = "pollOption"
    static let framesKind = "pollFrames"
    static let frameEpsilon: Double = 0.001
    static let optionMediaSize: CGFloat = 34
    static let optionMediaGap: CGFloat = 8
    static let springDuration: Double = 0.4
    static let percentAnimationWindow: CFAbsoluteTime = 0.25

    private struct PercentMemory {
        var value: Int
        var previous: Int
        var changed: CFAbsoluteTime
    }

    private static var percentMemory: [String: PercentMemory] = [:]

    static func generated(_ id: String, _ image: LoomPixelImage, _ frame: CGRect, alpha: CGFloat = 1, animation: Double = 0, mode: String = "stretch") -> ChatLoomDrawnElement {
        var element = ChatLoomDrawnGeneratedImages.element(id, image, frame, mode: mode)
        element.alpha = alpha
        element.animation = animation
        return element
    }

    static func addText(_ suffix: String, _ text: ChatDrawnSelectableText, at origin: CGPoint, shimmer mask: LoomPixelImage? = nil, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard text.layoutSize.width > 0, text.layoutSize.height > 0 else { return true }
        guard chrome.add(suffix, text, at: origin) != nil else { return false }
        let runs = ChatLoomDrawnHostText.runs(part: suffix, layout: text, origin: origin, fold: nil)
        chrome.extras.textRuns += runs
        chrome.extras.regions += runs.map { (region: $0.region, frame: $0.frame) }
        return addShimmer("\(suffix).shimmer", mask: mask, at: origin, to: &chrome)
    }

    static func addShimmer(_ id: String, mask: LoomPixelImage?, at origin: CGPoint, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let mask, let element = shimmer(id, mask: mask, at: origin) else { return true }
        return chrome.element(element)
    }

    static func percentAnimation(_ key: String, value: Int, now: CFAbsoluteTime) -> (from: Int, to: Int)? {
        guard var memory = percentMemory[key] else {
            if percentMemory.count >= 4096 { percentMemory.removeAll(keepingCapacity: true) }
            percentMemory[key] = PercentMemory(value: value, previous: value, changed: 0)
            return nil
        }
        if memory.value != value {
            memory.previous = memory.value
            memory.value = value
            memory.changed = now
            percentMemory[key] = memory
        }
        guard memory.previous != memory.value, now - memory.changed < percentAnimationWindow else { return nil }
        return (memory.previous, memory.value)
    }

    struct Attached {
        let layout: WPLayout?
        let map: TelegramMediaMap?
        let size: CGSize
    }

    static let optionMediaRadius: CGFloat = 8

    final class ExplanationBox {
        let value: Explanation
        init(_ value: Explanation) { self.value = value }
    }

    struct Explanation {
        let text: ChatDrawnSelectableText?
        let webpage: WPLayout?
        let size: CGSize
        let activity: PeerNameColors.Colors
        let fallback: ExplanationBox?

        init(text: ChatDrawnSelectableText?, webpage: WPLayout?, size: CGSize, activity: PeerNameColors.Colors, fallback: Explanation?) {
            self.text = text
            self.webpage = webpage
            self.size = size
            self.activity = activity
            self.fallback = fallback.map { ExplanationBox($0) }
        }
    }

    static let explanationTextInset = CGPoint(x: 8, y: 3)
    static let explanationCloseInset = CGPoint(x: 4, y: 4)
    static let solutionTopInset: CGFloat = 8
    static let solutionRightInset: CGFloat = 6

    struct Card {
        let message: Message
        let poll: TelegramMediaPoll
        let presentation: TelegramPresentationTheme
        let isIncoming: Bool
        let isBubbled: Bool
        let options: [ChatLoomPollOption]
        let optionMedia: [Media?]
        let title: ChatDrawnSelectableText
        let titleShimmer: LoomPixelImage?
        let description: ChatDrawnSelectableText?
        let foldedDescription: (any ChatDrawnFoldedCaption)?
        let type: ChatDrawnSelectableText
        let total: ChatDrawnSelectableText?
        let actionText: String?
        let actionEnabled: Bool
        let canAddOption: Bool
        let showResultsIn: Bool
        let showsSolution: Bool
        let explanation: Explanation?
        let attached: Attached?
        let account: Account?
        let timeDifference: TimeInterval
        let deadlineEnd: Int32?
        let isBotQuiz: Bool
    }

    static func draw(_ card: Card, chrome: inout ChatLoomDrawnChrome, listScale: CGFloat? = nil) -> ChatLoomTextBubble? {
        let options = card.options
        let optionMedia = card.optionMedia
        guard optionMedia.count == options.count else { return nil }
        let message = card.message
        let poll = card.poll
        let bubble = chrome.frame
        let additionInset: CGFloat = 6
        let inset: CGFloat = 11
        let origin = CGPoint(x: card.isBubbled ? bubble.minX + (card.isIncoming ? additionInset : 0) : chrome.content.minX - inset,
                             y: chrome.content.minY)
        let viewWidth = card.isBubbled ? bubble.width - additionInset : chrome.content.width
        let spacing = ChatHistoryMetrics.defaultContentInnerInset
        let token = ChatLoomDrawnWebpage.messageToken(message)
        guard viewWidth > 0 else { return nil }

        var y: CGFloat = 0

        let title = card.title
        var explanationShown = false
        var explanationHeight: CGFloat = 0
        if let explanation = card.explanation {
            let scale = listScale ?? card.presentation.scaleFactor
            for candidate in [explanation, explanation.fallback?.value].compactMap({ $0 }) {
                let frame = CGRect(x: origin.x + inset, y: origin.y, width: candidate.size.width, height: candidate.size.height)
                let snapshot = chrome
                if addExplanation(candidate, frame: frame, message: message, scale: scale, to: &chrome) {
                    explanationShown = true
                    break
                }
                chrome = snapshot
            }
            explanationHeight = explanation.size.height + spacing
        }
        var attachedHeight: CGFloat = 0
        if let attached = card.attached {
            let frame = CGRect(x: origin.x + inset, y: origin.y + explanationHeight, width: attached.size.width, height: attached.size.height)
            let snapshot = chrome
            if !addAttached(attached, frame: frame, account: card.account, presentation: card.presentation, token: token, to: &chrome) {
                chrome = snapshot
            }
            attachedHeight = attached.size.height + spacing
        }
        let leading = explanationHeight + attachedHeight
        let titlePoint = CGPoint(x: origin.x + inset, y: origin.y + leading)
        guard let body = chrome.body(title, at: titlePoint) else { return nil }
        guard addShimmer("poll.title.shimmer", mask: card.options.isEmpty ? nil : card.titleShimmer, at: titlePoint, to: &chrome) else { return nil }
        y += leading + title.layoutSize.height + spacing

        if let folded = card.foldedDescription {
            let point = CGPoint(x: origin.x + inset, y: origin.y + y)
            chrome.extras.parts += folded.parts(origin: point, prefix: "pd")
            let runs = folded.runs(origin: point, prefix: "pd", unfoldedPart: "t")
            chrome.extras.textRuns += runs
            chrome.extras.regions += runs.map { (region: $0.region, frame: $0.frame) }
            chrome.families.formUnion(folded.families)
            y += folded.size.height + spacing
        } else if let description = card.description {
            guard addText("pd", description, at: CGPoint(x: origin.x + inset, y: origin.y + y), to: &chrome) else { return nil }
            y += description.layoutSize.height + spacing
        }

        let type = card.type
        let typeFrame = CGRect(x: origin.x + inset, y: origin.y + y, width: type.layoutSize.width, height: type.layoutSize.height)
        guard addText("pt", type, at: typeFrame.origin, to: &chrome) else { return nil }
        y += type.layoutSize.height

        let optionsTop = y
        var optionsHeight: CGFloat = 0
        let now = CFAbsoluteTimeGetCurrent()
        let scale = listScale ?? System.backingScale
        guard let plans = optionChromePlans(options, width: viewWidth, scale: scale), plans.count == options.count else { return nil }
        for (option, plan) in zip(options, plans) {
            let rect = CGRect(x: origin.x, y: origin.y + optionsTop + optionsHeight, width: viewWidth, height: option.contentHeight)
            chrome.anchor(optionAnchor(option.identifier), rect)
            guard case let .record(plan) = plan,
                  addOption(option, plan: plan, rect: rect, message: message, account: card.account, token: token, now: now, scale: scale,
                            to: &chrome) else { return nil }
            optionsHeight += option.contentHeight
        }

        let colors = card.presentation.chat.bubble(card.isIncoming, card.isBubbled)
        guard let prepared = footerOutput("prepare", [.record([
            "width": .double(viewWidth), "inset": .double(optionInset), "leading": .double(ChatHistoryMetrics.current.pollAnswerLeading), "add": .bool(card.canAddOption),
            "public": .bool(poll.publicity == .public), "enabled": .bool(card.actionEnabled)
        ])]) else { return nil }
        func tint(_ color: PlatformColor, _ value: Value?) -> PlatformColor {
            value?.asDouble.map { color.withAlphaComponent($0) } ?? color
        }
        let add = prepared["addWidth"]?.asDouble.map { width in
            let color = tint(colors.grayText, prepared["addAlpha"])
            return (icon: addOptionIcon(color), label: addOptionLabel(color, width: width))
        }
        let action = card.actionText.map { actionStyle($0, color: tint(colors.activity, prepared["actionAlpha"])) }
        func measure(_ size: CGSize?) -> Value {
            size.map { .list([.double($0.width), .double($0.height)]) } ?? .null
        }
        guard let footer = footerOutput("place", [
            .record([
                "x": .double(origin.x), "y": .double(origin.y), "width": .double(viewWidth), "inset": .double(optionInset), "leading": .double(ChatHistoryMetrics.current.pollAnswerLeading),
                "scale": .double(scale), "spacing": .double(spacing), "optionsTop": .double(optionsTop),
                "optionsHeight": .double(optionsHeight), "typeEnd": .double(typeFrame.maxY - origin.y),
                "addHeight": .double(Double(options.first?.contentHeight ?? addOptionFallbackHeight)), "deadlineHeight": .double(resultsInHeight)
            ]),
            .record(["icon": measure(add?.icon.backingSize), "add": measure(add?.label.layoutSize), "total": measure(card.total?.layoutSize),
                     "button": measure(action?.size), "action": measure(action?.text.layoutSize)])
        ]) else { return nil }

        if let add {
            guard let icon = ChatScreenLoomLayout.rect(footer["addIcon"]), let anchor = ChatScreenLoomLayout.rect(footer["add"]),
                  let title = ChatScreenLoomLayout.point(footer["addTitle"]),
                  chrome.element(generated("poll.addOption.icon", add.icon, icon)),
                  addText("pao", add.label, at: title, to: &chrome) else { return nil }
            chrome.anchor("poll:addOption", anchor)
        }
        if let total = card.total {
            guard let point = ChatScreenLoomLayout.point(footer["total"]), addText("ptv", total, at: point, to: &chrome) else { return nil }
        }
        if let action {
            guard let anchor = ChatScreenLoomLayout.rect(footer["action"]), let point = ChatScreenLoomLayout.point(footer["actionTitle"]),
                  addText("pa", action.text, at: point, to: &chrome) else { return nil }
            chrome.anchor("poll:action", anchor)
        }

        if card.showResultsIn, let deadlineEnd = card.deadlineEnd {
            guard let rect = ChatScreenLoomLayout.rect(footer["deadline"]) else { return nil }
            let reading = resultsIn(until: deadlineEnd, now: currentTimestamp(card.timeDifference))
            var element = ChatLoomDrawnElement.rect(resultsInID, rect, color: colors.grayText)
            element.custom = timeKind
            element.extra = ["title": .string(reading.text), "fs": .double(Double(LoomFont.normal(.small).pointSize))]
            guard chrome.element(element) else { return nil }
            if let item = chrome.rowItem {
                let difference = card.timeDifference
                var wasLive = reading.live
                var armed = false
                ChatLoomDrawnCountdown.watch(item, id: resultsInID) { [weak item] in
                    let reading = resultsIn(until: deadlineEnd, now: currentTimestamp(difference))
                    if armed, wasLive, !reading.live, let item { ChatLoomDrawnRichTextRefresh.invalidate(item) }
                    wasLive = reading.live
                    return reading
                }
                armed = true
            }
        }

        if card.showsSolution, !explanationShown {
            let image = solutionIcon(card.presentation, isIncoming: card.isIncoming, isBubbled: card.isBubbled)
            let size = image.backingSize
            let rect = CGRect(x: origin.x + viewWidth - size.width - solutionRightInset, y: typeFrame.minY - solutionTopInset, width: size.width, height: size.height)
            guard chrome.element(custom(popKind, id: "poll.solution", frame: rect, alpha: 1, animation: 0.3, name: ChatLoomDrawnGeneratedImages.name(image),
                                        extra: ["sc": .double(1)])) else { return nil }
            chrome.anchor("poll:solution", rect)
        }

        if !card.isBotQuiz {
            let voters = poll.results.recentVoters.compactMap { message.peers[$0] }
            if !voters.isEmpty {
                let point = CGPoint(x: typeFrame.maxX + 6, y: typeFrame.minY)
                guard addAvatars(voters, at: point, id: "poll.voters", message: message, to: &chrome) else { return nil }
                chrome.anchor("poll:voters", CGRect(x: point.x, y: point.y, width: avatarStackWidth(voters.count), height: avatarSize))
            }
        }

        return chrome.bubble(body: body)
    }

    static func currentTimestamp(_ timeDifference: TimeInterval) -> Int32 {
        Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970 + timeDifference)
    }

    private static let footerDocument = try? LoomScreenSource.bundled(id: "chat.history.poll.footer-presentation", bundle: .module).bundledDocument()

    private final class FooterLanguage: LoomEnvironment {
        func localized(_ key: String) -> String { translate(key: key, []) }

        func formatted(_ key: String, _ args: [Value]) -> String? {
            if key == "ChatPoll.ViewVotes_other", let count = args.first?.asInt { return L.chatPoll.viewVotes(count) }
            guard let argument = args.first?.asString else { return nil }
            switch key {
            case "MessageTimer.ShortDays": return L.messageTimer.shortDays(argument)
            case "ChatPoll.ResultsIn": return L.chatPoll.resultsIn(argument)
            default: return nil
            }
        }
    }

    private static let footerEvaluator = LoomDocumentEvaluator(id: "chat.history.poll.footer-presentation",
        document: footerDocument, environment: { FooterLanguage() }, trust: .app)

    private static func footerOutput(_ handler: String, _ arguments: [Value]) -> LoomRecord? {
        guard case let .record(output)? = footerEvaluator.value(handler, arguments, slot: "output") else { return nil }
        return output
    }

    static func resultsIn(until end: Int32, now: Int32) -> ChatLoomDrawnCountdown.Reading {
        let reading = footerOutput("read", [.int(Int(end)), .int(Int(now))])
        return .init(text: reading?["title"]?.asString ?? "", live: reading?["live"]?.isTruthy == true)
    }

    static func actionLabel(closed: Bool, multiple: Bool, selected: Bool, botQuiz: Bool, isPublic: Bool, count: Int32) -> String? {
        footerEvaluator.value("label", [.record(["closed": .bool(closed), "multiple": .bool(multiple), "selected": .bool(selected), "botQuiz": .bool(botQuiz), "public": .bool(isPublic), "count": .int(Int(count))])], slot: "output")?.asString
    }

    static func addAttached(_ attached: Attached, frame: CGRect, account: Account?, presentation: TelegramPresentationTheme, token: String,
                            to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard ChatLoomDrawnChrome.valid(frame) else { return false }
        if let layout = attached.layout {
            guard let host = chrome.rowItem as? ChatLoomWebpageHost else { return false }
            ChatLoomDrawnWebpage.track(token, item: host)
            guard ChatDrawnRowsHooks.shared.addPollWebpageMedia(layout, frame, token, &chrome) else { return false }
            chrome.families.insert(.webpage)
            return true
        }
        guard let map = attached.map, let account else { return false }
        let name = mapImage(map, key: "pollmap:\(token)", size: frame.size, radius: .cornerRadius, account: account)
        guard chrome.element(.source("poll.media", name, frame, mode: "stretch")) else { return false }
        let pin = presentation.icons[.chatMapPin]
        guard chrome.element(generated("poll.media.pin", pin, frame.roundedCenter(pin.backingSize))) else { return false }
        chrome.anchor("poll:media", frame)
        return true
    }

    private static func mapImage(_ map: TelegramMediaMap, key: String, size: CGSize, radius: CGFloat, account: Account) -> String {
        let resource = MapSnapshotMediaResource(latitude: map.latitude, longitude: map.longitude, width: Int32(size.width) * 2, height: Int32(size.height) * 2, zoom: 15)
        let arguments = TransformImageArguments(corners: LoomImageOptions(radius: radius), imageSize: size, boundingSize: size)
        let name = "\(ChatLoomDrawnWebpage.imagePrefix)\(key):\(map.latitude),\(map.longitude):\(ChatLoomDrawnWebpage.argumentsToken(arguments))"
        return ChatLoomDrawnWebpage.store(name, .transform(signal: { _ in chatMapSnapshotImage(account: account, resource: resource) }, arguments: arguments))
    }

    static func addOptionMedia(_ media: Media, id: String, frame: CGRect, message: Message, account: Account, token: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let boundingSize = frame.size
        if let file = media as? TelegramMediaFile {
            if file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
                return chrome.element(ChatLoomDrawnWebpage.staticSticker(file, id: id, frame: frame, account: account, small: true))
            }
            guard file.isVideo else { return false }
            let reference = FileMediaReference.message(message: MessageReference(message), media: file)
            let arguments = TransformImageArguments(corners: LoomImageOptions(radius: optionMediaRadius), imageSize: file.dimensions?.size ?? boundingSize,
                                                    boundingSize: boundingSize)
            let fileToken = ChatLoomDrawnWebpage.mediaToken(file.id) ?? "file"
            let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)pollopt:\(token):\(id):\(fileToken):\(ChatLoomDrawnWebpage.argumentsToken(arguments))",
                                                  .transform(signal: { scale in chatMessageVideo(account: account, fileReference: reference, scale: scale) }, arguments: arguments))
            return chrome.element(.source(id, name, frame, mode: "stretch"))
        } else if let image = media as? TelegramMediaImage {
            let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
            let arguments = TransformImageArguments(corners: LoomImageOptions(radius: optionMediaRadius),
                                                    imageSize: largestImageRepresentation(image.representations)?.dimensions.size ?? boundingSize,
                                                    boundingSize: boundingSize)
            let imageToken = ChatLoomDrawnWebpage.mediaToken(image.imageId) ?? "img"
            let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)pollopt:\(token):\(id):\(imageToken):\(ChatLoomDrawnWebpage.argumentsToken(arguments))",
                                                  .transform(signal: { scale in
                                                      chatMessagePhoto(account: account, imageReference: reference, scale: scale, synchronousLoad: false, autoFetchFullSize: true)
                                                  }, arguments: arguments))
            return chrome.element(.source(id, name, frame, mode: "stretch"))
        } else if let map = media as? TelegramMediaMap {
            let name = mapImage(map, key: "pollopt:\(token):\(id)", size: boundingSize, radius: optionMediaRadius, account: account)
            return chrome.element(.source(id, name, frame, mode: "stretch"))
        }
        return false
    }

    static func solutionIcon(_ presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool) -> LoomPixelImage {
        let icons = presentation.icons
        guard isBubbled else { return icons[.chat_quiz_explanation] }
        return isIncoming ? icons[.chat_quiz_explanation_bubble_incoming] : icons[.chat_quiz_explanation_bubble_outgoing]
    }

    private static let explanationCloseIcons = ChatLoomDrawnCache<String, LoomPixelImage>(limit: 16)

    static func explanationCloseIcon(_ color: PlatformColor) -> LoomPixelImage {
        explanationCloseIcons.value("\(color.argb)|\(System.backingScale)") { TelegramThemeHooks.shared.image(.iconBrowserCloseTab).precomposed(color) }
    }

    static func addExplanation(_ explanation: Explanation, frame: CGRect, message: Message, scale: CGFloat, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let activity = explanation.activity
        guard ChatLoomDrawnChrome.valid(frame) else { return false }
        if let webpage = explanation.webpage {
            guard let host = chrome.rowItem as? ChatLoomWebpageHost,
                  ChatDrawnRowsHooks.shared.addWebpage(webpage, frame, message, host, scale, true, &chrome) else { return false }
            chrome.families.insert(.webpage)
        } else if let text = explanation.text {
            guard let bar = ChatLoomReplyBar(colors: activity, frame: CGRect(x: 0, y: 0, width: 3, height: frame.height)),
                  chrome.element(.barBox("poll.explanation", frame, color: activity.main.withAlphaComponent(0.1), radius: .cornerRadius, bar: bar)) else { return false }
            chrome.anchor("poll:explanation", frame)
            let textOrigin = CGPoint(x: frame.minX + explanationTextInset.x, y: frame.minY + explanationTextInset.y)
            guard addText("pex", text, at: textOrigin, to: &chrome) else { return false }
        } else {
            return false
        }
        let close = explanationCloseIcon(activity.main)
        let closeSize = close.backingSize
        let closeFrame = CGRect(x: frame.maxX - closeSize.width - explanationCloseInset.x, y: frame.minY + explanationCloseInset.y,
                                width: closeSize.width, height: closeSize.height)
        guard chrome.element(generated("poll.explanation.close", close, closeFrame)) else { return false }
        chrome.anchor("poll:explanation:close", closeFrame)
        return true
    }

    static func percentFrames(_ id: String, from: Int, to: Int, incoming: Bool, bubbled: Bool, presentation: TelegramPresentationTheme, frame: CGRect) -> ChatLoomDrawnElement {
        let duration = springDuration / 2
        let images = presentation.chat.pollPercentAnimatedIcons(incoming, bubbled, from: CGFloat(from), to: CGFloat(to), duration: duration)
        var spans: [(image: LoomPixelImage, start: Int, end: Int)] = []
        for (index, image) in images.enumerated() {
            if let last = spans.last, last.image === image {
                spans[spans.count - 1].end = index + 1
            } else {
                spans.append((image, index, index + 1))
            }
        }
        let count = Double(max(images.count, 1))
        var frames: [Value] = []
        for (index, span) in spans.enumerated() {
            let start = Double(span.start) / count
            let end = Double(span.end) / count
            var opacities: [Double] = []
            var times: [Double] = []
            if start > 0 {
                opacities += [0, 0]
                times += [0, start]
            }
            opacities.append(1)
            times.append(start > 0 ? min(1, start + frameEpsilon) : 0)
            if end < 1 {
                opacities += [1, 0, 0]
                times += [end, min(1, end + frameEpsilon), 1]
            } else {
                opacities.append(1)
                times.append(1)
            }
            frames.append(.record(LoomRecord([
                "k": .string("f\(index)"), "n": .string(ChatLoomDrawnGeneratedImages.name(span.image)), "o": .double(0),
                "ko": .list(opacities.map(Value.double)), "kt": .list(times.map(Value.double))
            ])))
        }
        let final = presentation.chat.pollPercentAnimatedIcon(incoming, bubbled, value: to)
        frames.append(.record(LoomRecord([
            "k": .string("final"), "n": .string(ChatLoomDrawnGeneratedImages.name(final)), "o": .double(1),
            "ko": .list([.double(0), .double(0)]), "kt": .list([.double(0), .double(1)])
        ])))
        return custom(framesKind, id: id, frame: frame, extra: ["fr": .list(frames), "d": .double(duration)])
    }

    static func optionAnchor(_ identifier: Data) -> String {
        "poll:option:\(identifier.base64EncodedString())"
    }

    private static let optionChromeDocument = try? LoomScreenSource.bundled(id: "chat.history.poll.option-presentation", bundle: .module).bundledDocument()

    private static let optionEvaluator = LoomDocumentEvaluator(id: "chat.history.poll.option-presentation",
        document: optionChromeDocument, trust: .app)

    private static func optionChromePlans(_ options: [ChatLoomPollOption], width: CGFloat, scale: CGFloat) -> [Value]? {
        let facts = options.map { option -> Value in
            .record([
                "fraction": option.percent.map { .double($0.isNaN ? 1 : Double($0)) } ?? .null,
                "leftInset": .double(option.leftOptionInset), "hasMedia": .bool(option.anyOptionHasMedia),
                "selected": .bool(option.isSelected), "correct": option.isCorrect.map(Value.bool) ?? .null,
                "quiz": .bool(option.isQuiz), "hidden": .bool(option.hideResults), "pending": .bool(option.isMultipleSelected),
                "loading": .bool(option.isLoading), "incoming": .bool(option.isIncoming), "bubbled": .bool(option.isBubbled)
            ])
        }
        let metrics: Value = .record(["width": .double(width), "scale": .double(scale), "barHeight": .double(progressHeight),
                                      "optionInset": .double(optionInset), "mediaWidth": .double(optionMediaSize), "mediaGap": .double(optionMediaGap)])
        return optionEvaluator.value("place", [.list(facts), metrics], slot: "options")?.asList
    }

    private static func addOption(_ option: ChatLoomPollOption, plan: LoomRecord, rect: CGRect, message: Message, account: Account?,
                                  token: String, now: CFAbsoluteTime, scale: CGFloat, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let optionKey = option.identifier.base64EncodedString()
        let id = "poll.o\(optionKey)"
        let chat = option.presentation.chat
        let incoming = option.isIncoming
        let bubbled = option.isBubbled
        let icons = option.presentation.icons
        let colors = chat.bubble(incoming, bubbled)
        let isMultiple = option.isMultipleChoice
        func selectedIcon() -> LoomPixelImage {
            isMultiple ? chat.pollSquareSelected(incoming, bubbled, icons: icons) : chat.pollSelected(incoming, bubbled, icons: icons)
        }
        func selectionIcon() -> LoomPixelImage {
            isMultiple ? chat.pollSquareSelection(incoming, bubbled, icons: icons) : chat.pollSelection(incoming, bubbled, icons: icons)
        }
        func unselectedIcon() -> LoomPixelImage {
            isMultiple ? chat.pollSquareUnselected(incoming, bubbled, icons: icons) : chat.pollOptionUnselectedImage(incoming, bubbled, icons: icons)
        }

        let name = option.nameText
        let shownSelection = plan["selector"]?.asString == "selected" ? selectionIcon() : unselectedIcon()
        let voters = option.recentVoters.compactMap { message.peers[$0] }
        guard let frames = ChatHistoryStatus.plan("pollOptionFrames", [
            "m": ChatHistoryMetrics.current.pollLayout, "scale": .double(scale), "border": .double(CGFloat.borderSize),
            "x": .double(rect.minX), "y": .double(rect.minY), "w": .double(rect.width), "h": .double(rect.height),
            "left": .double(option.leftOptionInset), "nameHeight": .double(name.layoutSize.height),
            "progress": plan["tw"] ?? .null, "busy": plan["busy"] ?? .null,
            "inset": .double(optionInset), "mediaSize": .double(optionMediaSize), "mediaGap": .double(optionMediaGap),
            "hasMedia": .bool(option.anyOptionHasMedia), "voters": .int(voters.count),
            "selection": ChatHistoryStatus.size(shownSelection.backingSize), "countSize": ChatHistoryStatus.size(option.voteCountText?.layoutSize)
        ]), let namePoint = ChatScreenLoomLayout.point(frames["name"]),
           let percentFrame = ChatScreenLoomLayout.rect(frames["percent"]),
           case let .record(geometry)? = frames["fields"],
           addText("\(id).n", name, at: namePoint, shimmer: option.nameShimmer, to: &chrome) else { return false }
        let votedColor: PlatformColor
        switch plan["tint"]?.asString {
        case "correct": votedColor = colors.greenUI
        case "incorrect": votedColor = colors.redUI
        default: votedColor = colors.activity
        }
        let trackColor = (plan["usesResultTint"]?.isTruthy == true ? votedColor : colors.grayText).withAlphaComponent(0.2)
        let poppedImage: LoomPixelImage
        switch plan["marker"]?.asString {
        case "correct": poppedImage = chat.pollSelectedCorrect(incoming, bubbled, icons: icons)
        case "incorrect": poppedImage = chat.pollSelectedIncorrect(incoming, bubbled, icons: icons)
        default: poppedImage = selectedIcon()
        }
        let percentValue = Int(option.realPercent)
        let animation = option.percent == nil ? nil : percentAnimation("\(token).\(optionKey)", value: percentValue, now: now)

        var fields = Dictionary(uniqueKeysWithValues: geometry.map { ($0.key, $0.value) })
        fields["bc"] = ChatLoomDrawnRecord.color(colors.pollOptionBorder)
        fields["tc"] = ChatLoomDrawnRecord.color(trackColor)
        fields["fc"] = ChatLoomDrawnRecord.color(votedColor)
        fields["pn"] = .string(ChatLoomDrawnGeneratedImages.name(poppedImage))
        fields["sn"] = .string(ChatLoomDrawnGeneratedImages.name(shownSelection))
        for key in ["fw", "s", "pa", "sc", "sa"] {
            guard let value = plan[key]?.asFiniteDouble else { return false }
            fields[key] = .double(value)
        }
        if let animation {
            let frames = percentFrames("\(id).percentCount", from: animation.from, to: animation.to, incoming: incoming, bubbled: bubbled,
                                       presentation: option.presentation, frame: percentFrame)
            fields["qf"] = frames.extra["fr"] ?? .list([])
        } else {
            let image = option.percent == nil ? chat.pollPercentAnimatedIcon(incoming, bubbled, value: 0) : (option.percentImage ?? chat.pollPercentAnimatedIcon(incoming, bubbled, value: percentValue))
            fields["qn"] = .string(ChatLoomDrawnGeneratedImages.name(image))
        }
        if plan["busy"]?.isTruthy == true {
            fields["nc"] = ChatLoomDrawnRecord.color(colors.activity)
        }
        guard chrome.element(custom(optionKind, id: id, frame: rect, extra: fields)) else { return false }

        if let media = option.media, let account {
            guard let mediaFrame = ChatScreenLoomLayout.rect(frames["media"]) else { return false }
            if addOptionMedia(media, id: "\(id).media", frame: mediaFrame, message: message, account: account, token: token, to: &chrome) {
                chrome.anchor(optionAnchor(option.identifier) + ":media", mediaFrame)
            }
        }
        if !voters.isEmpty {
            guard let frame = ChatScreenLoomLayout.rect(frames["voters"]),
                  addAvatars(voters, at: frame.origin, id: "\(id).voters", message: message, to: &chrome) else { return false }
            chrome.anchor(optionAnchor(option.identifier) + ":voters", frame)
        }
        if let count = option.voteCountText {
            guard let point = ChatScreenLoomLayout.point(frames["count"]),
                  addText("\(id).c", count, at: point, to: &chrome) else { return false }
        }
        return true
    }
}
