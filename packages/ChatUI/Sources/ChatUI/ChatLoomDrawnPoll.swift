import Cocoa
import AudioPlayerCore
import ColorPalette
import FoundationUtils
import InlineStickerLayer
import LoomCore
import LoomUI
import Localization
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

struct ChatLoomPollOption {
    let identifier: Data
    let nameText: ChatDrawnSelectableText
    let percent: Float?
    let realPercent: Float
    let voteCount: Int32
    let isSelected: Bool
    let isIncoming: Bool
    let isBubbled: Bool
    let isLoading: Bool
    let isCorrect: Bool?
    let isQuiz: Bool
    let isMultipleSelected: Bool
    let isMultipleChoice: Bool
    let isTranslateLoading: Bool
    let recentVoters: [PeerId]
    let voteCountText: ChatDrawnSelectableText?
    let hasMedia: Bool
    let media: Media?
    let anyOptionHasMedia: Bool
    let hideResults: Bool
    let contentHeight: CGFloat
    let leftOptionInset: CGFloat
    let percentImage: CGImage?
    let presentation: TelegramPresentationTheme
}

enum ChatLoomDrawnPoll {
    static let mediaKind = "poll"
    static let avatarKind = "pollAvatar"
    static let optionInset: CGFloat = 13
    static let progressHeight: CGFloat = 5
    static let selectedSize: CGFloat = 12
    static let percentSize = NSMakeSize(36, 16)
    static let spaceBetweenTexts: CGFloat = 6
    static let spinnerSize: CGFloat = 18
    static let avatarSize: CGFloat = 16
    static let avatarSpacing: CGFloat = 15
    static let avatarLimit = 3
    static let timeKind = "pollTime"
    static let resultsInID = "pollTime"
    static let addOptionTextX: CGFloat = 46
    static let addOptionIconBox: CGFloat = 22
    static let addOptionFallbackHeight: CGFloat = 33
    static let resultsInHeight: CGFloat = 16
    static let actionPadding = NSMakeSize(10, 4)
    static let opacityDuration: Double = 0.4

    struct ActionStyle {
        let text: TextViewLayout
        let size: NSSize
    }

    private static var addOptionIcons: [String: CGImage] = [:]
    private static var addOptionLabels: [String: TextViewLayout] = [:]
    private static var actionLayouts: [String: TextViewLayout] = [:]
    private static var avatarMasks: [CGFloat: CGImage] = [:]

    static func addOptionIcon(_ color: NSColor) -> CGImage {
        let key = "\(color.argb)|\(System.backingScale)"
        if let cached = addOptionIcons[key] { return cached }
        if addOptionIcons.count >= 16 { addOptionIcons.removeAll(keepingCapacity: true) }
        let image = TelegramThemeHooks.shared.image(.menuAdd).precomposed(color)
        addOptionIcons[key] = image
        return image
    }

    static func addOptionLabel(_ color: NSColor, width: CGFloat) -> TextViewLayout {
        let text = L.chatPoll.addOption
        let key = "\(text)|\(color.argb)|\(width)|\(System.backingScale)"
        if let cached = addOptionLabels[key] { return cached }
        if addOptionLabels.count >= 32 { addOptionLabels.removeAll(keepingCapacity: true) }
        let layout = TextViewLayout(.initialize(string: text, color: color, font: .normal(.text)), maximumNumberOfLines: 1)
        layout.measure(width: width)
        addOptionLabels[key] = layout
        return layout
    }

    static func actionStyle(_ text: String, color: NSColor) -> ActionStyle {
        let key = "\(text)|\(color.argb)|\(System.backingScale)"
        let layout: TextViewLayout
        if let cached = actionLayouts[key] {
            layout = cached
        } else {
            if actionLayouts.count >= 32 { actionLayouts.removeAll(keepingCapacity: true) }
            layout = TextViewLayout(.initialize(string: text, color: color, font: .normal(.text)), maximumNumberOfLines: 1, truncationType: .end, alignment: .center)
            layout.measure(width: .greatestFiniteMagnitude)
            actionLayouts[key] = layout
        }
        let size = NSMakeSize(layout.layoutSize.width + actionPadding.width, layout.layoutSize.height + actionPadding.height)
        return ActionStyle(text: layout, size: size)
    }

    static func avatarMask() -> CGImage? {
        let scale = System.backingScale
        if let cached = avatarMasks[scale] { return cached }
        let side = avatarSize
        let image = generateImage(NSMakeSize(side, side), contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            ctx.setBlendMode(.copy)
            ctx.setFillColor(NSColor.clear.cgColor)
            ctx.fillEllipse(in: CGRect(x: -avatarSpacing, y: 0, width: side, height: side).insetBy(dx: -1, dy: -1))
        }, scale: scale)
        if let image { avatarMasks[scale] = image }
        return image
    }

    static func avatarToken(_ message: Message, peer: Peer) -> String {
        let photo = peer.smallProfileImage?.resource.id.stringRepresentation ?? ""
        return "poll_\(message.id.peerId.toInt64())_\(message.id.namespace)_\(message.id.id)_\(peer.id.toInt64())_\(photo)"
    }

    static func avatarStackWidth(_ count: Int) -> CGFloat {
        avatarSpacing * CGFloat(count) + 2
    }

    static func addAvatars(_ peers: [Peer], at origin: CGPoint, id: String, message: Message, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let shown = Array(peers.prefix(avatarLimit))
        for index in shown.indices.reversed() {
            let peer = shown[index]
            let rect = CGRect(x: origin.x + avatarSpacing * CGFloat(index), y: origin.y, width: avatarSize, height: avatarSize)
            let name = ChatLoomDrawnRichImages.avatar(peer, token: avatarToken(message, peer: peer), font: .avatar(8.0))
            let element: ChatLoomDrawnElement
            if index == 0 {
                element = .source("\(id).a\(index)", name, rect, mode: "stretch")
            } else {
                guard let mask = avatarMask() else { return false }
                var cut = ChatLoomDrawnGeneratedImages.element("\(id).a\(index)", mask, rect)
                cut.custom = avatarKind
                cut.extra = ["av": .string(name)]
                element = cut
            }
            guard chrome.element(element) else { return false }
        }
        return true
    }

    @discardableResult
    static func addText(_ suffix: String, _ layout: TextViewLayout, at origin: CGPoint, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard layout.layoutSize.width > 0, layout.layoutSize.height > 0 else { return true }
        return chrome.add(suffix, layout, at: origin) != nil
    }

    static let barKind = "pollBar"
    static let popKind = "pollPop"
    static let optionKind = "pollOption"
    static let shimmerKind = "pollShimmer"
    static let spoilerKind = "pollSpoiler"
    static let framesKind = "pollFrames"
    static let statusSide: CGFloat = 40
    static let frameEpsilon: Double = 0.001
    static let optionMediaSize: CGFloat = 34
    static let optionMediaGap: CGFloat = 8
    static let springDuration: Double = 0.4
    static let popSpringDuration: Double = 0.4
    static let percentAnimationWindow: CFAbsoluteTime = 0.25
    static let shimmerBase = NSColor(rgb: 0x748391, alpha: 0.2)
    static let shimmerShine = NSColor(rgb: 0x748391, alpha: 0.35)

    private struct PercentMemory {
        var value: Int
        var previous: Int
        var changed: CFAbsoluteTime
    }

    private static var percentMemory: [String: PercentMemory] = [:]
    private static var flippedBlocks: [ObjectIdentifier: (source: CGImage, flipped: CGImage)] = [:]
    private static let plainCopies = NSMapTable<TextViewLayout, TextViewLayout>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

    static func messageToken(_ message: Message) -> String {
        "\(message.id.peerId.toInt64())_\(message.id.namespace)_\(message.id.id)"
    }

    static func generated(_ id: String, _ image: CGImage, _ frame: CGRect, alpha: CGFloat = 1, animation: Double = 0, mode: String = "stretch") -> ChatLoomDrawnElement {
        var element = ChatLoomDrawnGeneratedImages.element(id, image, frame, mode: mode)
        element.alpha = alpha
        element.animation = animation
        return element
    }

    static func custom(_ kind: String, id: String, frame: CGRect, color: NSColor? = nil, radius: CGFloat = 0, continuous: Bool = true,
                       alpha: CGFloat = 1, animation: Double = 0, name: String? = nil, extra: [String: Value] = [:]) -> ChatLoomDrawnElement {
        var element = ChatLoomDrawnElement(kind: name == nil ? .rect : .image, id: id, frame: frame, color: color, radius: radius)
        element.continuous = continuous
        element.name = name
        element.alpha = alpha
        element.animation = animation
        element.custom = kind
        element.extra = extra
        return element
    }

    static func plainCopy(_ layout: TextViewLayout) -> TextViewLayout {
        guard layout.maskBlockImage.1 != nil else { return layout }
        if let cached = plainCopies.object(forKey: layout), cached.constrainedWidth == layout.constrainedWidth,
           cached.attributedString.isEqual(to: layout.attributedString) { return cached }
        let copy = TextViewLayout(layout.attributedString, alwaysStaticItems: true)
        copy.measure(width: layout.constrainedWidth)
        plainCopies.setObject(copy, forKey: layout)
        return copy
    }

    static func flippedBlock(_ image: CGImage) -> CGImage? {
        let id = ObjectIdentifier(image)
        if let cached = flippedBlocks[id], cached.source === image { return cached.flipped }
        if flippedBlocks.count >= 32 { flippedBlocks.removeAll(keepingCapacity: true) }
        let size = image.backingSize
        guard let flipped = generateImage(size, contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: CGRect(origin: .zero, size: size))
        }, scale: CGFloat(image.width) / max(size.width, 1)) else { return nil }
        flippedBlocks[id] = (image, flipped)
        return flipped
    }

    static func shimmer(_ id: String, layout: TextViewLayout, at origin: CGPoint) -> ChatLoomDrawnElement? {
        guard let block = layout.maskBlockImage.1, let flipped = flippedBlock(block) else { return nil }
        let size = block.backingSize
        let frame = CGRect(x: origin.x - 5, y: origin.y - 1, width: size.width, height: size.height)
        var element = custom(shimmerKind, id: id, frame: frame, color: shimmerBase, name: ChatLoomDrawnGeneratedImages.name(flipped),
                             extra: ["sh": .string(ChatLoomTextBubble.color(shimmerShine))])
        element.overlay = true
        return element
    }

    static func plainCopy(_ text: ChatDrawnSelectableText) -> ChatDrawnSelectableText {
        guard let layout = text as? TextViewLayout else { return text }
        return plainCopy(layout)
    }

    static func addText(_ suffix: String, _ text: ChatDrawnSelectableText, at origin: CGPoint, shimmering: Bool, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        if let layout = text as? TextViewLayout {
            return addText(suffix, layout, at: origin, shimmering: shimmering, to: &chrome)
        }
        guard text.layoutSize.width > 0, text.layoutSize.height > 0 else { return true }
        return chrome.add(suffix, text, at: origin) != nil
    }

    static func addText(_ suffix: String, _ layout: TextViewLayout, at origin: CGPoint, shimmering: Bool, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard layout.layoutSize.width > 0, layout.layoutSize.height > 0 else { return true }
        guard chrome.add(suffix, plainCopy(layout), at: origin) != nil else { return false }
        if ChatLoomDrawnHostText.structural(layout) {
            let runs = ChatLoomDrawnHostText.runs(part: suffix, layout: layout, origin: origin, fold: nil, messageId: nil)
            chrome.extras.textRuns += runs
            chrome.extras.regions += runs.map { (region: $0.region, frame: $0.frame) }
        }
        if shimmering, let element = shimmer("\(suffix).shimmer", layout: layout, at: origin) {
            guard chrome.element(element) else { return false }
        }
        return true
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
        let layout: WPMediaLayout?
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
        let description: ChatDrawnSelectableText?
        let foldedDescription: ChatCompactCaption.Layout?
        let type: ChatDrawnSelectableText
        let total: ChatDrawnSelectableText?
        let actionText: String?
        let actionEnabled: Bool
        let canAddOption: Bool
        let showResultsIn: Bool
        let isClosed: Bool
        let solutionRevealed: Bool
        let showsSolution: Bool
        let explanation: Explanation?
        let attached: Attached?
        let account: Account?
        let timeDifference: TimeInterval
        let deadlineEnd: Int32?
        let isBotQuiz: Bool
    }

    static func draw(_ card: Card, chrome: inout ChatLoomDrawnChrome, listScale: CGFloat? = nil) -> ChatLoomTextBubble? {
        func pixel(_ value: CGFloat) -> CGFloat { floorToScreenPixels(listScale ?? System.backingScale, value) }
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
        let token = messageToken(message)
        guard viewWidth > 0 else { return nil }

        var y: CGFloat = 0

        let title = plainCopy(card.title)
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
            if !addAttached(attached, frame: frame, message: message, account: card.account, presentation: card.presentation, token: token, to: &chrome) {
                chrome = snapshot
            }
            attachedHeight = attached.size.height + spacing
        }
        let leading = explanationHeight + attachedHeight
        let titlePoint = CGPoint(x: origin.x + inset, y: origin.y + leading)
        guard let body = chrome.body(title, at: titlePoint) else { return nil }
        if card.options.first?.isTranslateLoading == true, let layout = card.title as? TextViewLayout, let element = shimmer("poll.title.shimmer", layout: layout, at: titlePoint) {
            guard chrome.element(element) else { return nil }
        }
        y += leading + title.layoutSize.height + spacing

        if let folded = card.foldedDescription {
            let point = CGPoint(x: origin.x + inset, y: origin.y + y)
            chrome.extras.parts += folded.parts(origin: point, prefix: "pd")
            let runs = folded.runs(origin: point, prefix: "pd")
            chrome.extras.textRuns += runs
            chrome.extras.regions += runs.map { (region: $0.region, frame: $0.frame) }
            chrome.families.formUnion(folded.families)
            y += folded.size.height + spacing
        } else if let description = card.description {
            guard addText("pd", description, at: CGPoint(x: origin.x + inset, y: origin.y + y), shimmering: false, to: &chrome) else { return nil }
            y += description.layoutSize.height + spacing
        }

        let type = card.type
        let typeFrame = CGRect(x: origin.x + inset, y: origin.y + y, width: type.layoutSize.width, height: type.layoutSize.height)
        guard addText("pt", type, at: typeFrame.origin, shimmering: false, to: &chrome) else { return nil }
        y += type.layoutSize.height

        let optionsTop = y
        var optionsHeight: CGFloat = 0
        let now = CFAbsoluteTimeGetCurrent()
        for option in options {
            let rect = CGRect(x: origin.x, y: origin.y + optionsTop + optionsHeight, width: viewWidth, height: option.contentHeight)
            chrome.anchor(optionAnchor(option.identifier), rect)
            guard addOption(option, rect: rect, message: message, account: card.account, token: token, now: now, scale: listScale ?? System.backingScale,
                            to: &chrome) else { return nil }
            optionsHeight += option.contentHeight
        }

        if card.canAddOption {
            let gray = card.presentation.chat.grayText(card.isIncoming, card.isBubbled)
            let color = poll.publicity == .public ? gray : gray.withAlphaComponent(0.5)
            let buttonHeight = options.first?.contentHeight ?? addOptionFallbackHeight
            let button = CGRect(x: origin.x, y: origin.y + optionsTop + optionsHeight, width: viewWidth, height: buttonHeight)
            let icon = addOptionIcon(color)
            let iconSize = icon.backingSize
            let iconFrame = CGRect(x: button.minX + optionInset + (addOptionIconBox - iconSize.width) / 2, y: button.minY + (buttonHeight - iconSize.height) / 2,
                                   width: iconSize.width, height: iconSize.height)
            guard chrome.element(generated("poll.addOption.icon", icon, iconFrame)) else { return nil }
            let label = addOptionLabel(color, width: viewWidth - addOptionTextX - optionInset)
            guard addText("pao", label, at: CGPoint(x: button.minX + addOptionTextX, y: button.minY + (buttonHeight - label.layoutSize.height) / 2), shimmering: false, to: &chrome) else { return nil }
            chrome.anchor("poll:addOption", button)
            optionsHeight += buttonHeight
        }
        y += optionsHeight

        var totalMaxY: CGFloat?
        if let total = card.total {
            y += spacing + 3
            let point = CGPoint(x: origin.x + pixel((viewWidth - total.layoutSize.width) / 2), y: origin.y + y)
            guard addText("ptv", total, at: point, shimmering: false, to: &chrome) else { return nil }
            y += total.layoutSize.height
            totalMaxY = y
        }

        if let actionText = card.actionText {
            y += spacing - 1
            var color = card.presentation.chat.activityColor(card.isIncoming, card.isBubbled)
            if !card.actionEnabled { color = color.withAlphaComponent(0.5) }
            let style = actionStyle(actionText, color: color)
            let button = CGRect(x: origin.x + pixel((viewWidth - style.size.width) / 2), y: origin.y + y, width: style.size.width, height: style.size.height)
            let textPoint = CGPoint(x: button.minX + round((button.width - style.text.layoutSize.width) / 2),
                                    y: button.minY + floor((button.height - style.text.layoutSize.height) / 2))
            guard addText("pa", style.text, at: textPoint, shimmering: false, to: &chrome) else { return nil }
            chrome.anchor("poll:action", button)
        }

        if card.showResultsIn, let deadlineEnd = card.deadlineEnd {
            let resultsY = (totalMaxY ?? (typeFrame.maxY - origin.y)) + 2
            let rect = CGRect(x: origin.x, y: origin.y + resultsY, width: viewWidth, height: resultsInHeight)
            let color = card.presentation.chat.grayText(card.isIncoming, card.isBubbled)
            var element = ChatLoomDrawnElement.rect(resultsInID, rect, color: color)
            element.custom = timeKind
            element.extra = ["title": .string(resultsIn(until: deadlineEnd, now: currentTimestamp(card.timeDifference)).text), "fs": .double(Double(NSFont.normal(.small).pointSize))]
            guard chrome.element(element) else { return nil }
            if let item = chrome.rowItem {
                let difference = card.timeDifference
                var wasLive = resultsIn(until: deadlineEnd, now: currentTimestamp(difference)).live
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

    static func timeText(remaining: Int) -> String {
        if remaining >= 86400 { return L.messageTimer.shortDays("\(remaining / 86400)") }
        let hours = remaining / 3600
        let minutes = (remaining % 3600) / 60
        let seconds = remaining % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds) : String(format: "%02d:%02d", minutes, seconds)
    }

    static func resultsIn(until end: Int32, now: Int32) -> ChatLoomDrawnCountdown.Reading {
        let remaining = max(0, Int(end - now))
        return .init(text: L.chatPoll.resultsIn(timeText(remaining: remaining)), live: remaining > 0)
    }

    static func addAttached(_ attached: Attached, frame: CGRect, message: Message, account: Account?, presentation: TelegramPresentationTheme, token: String,
                            to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard ChatLoomDrawnChrome.valid(frame) else { return false }
        if let layout = attached.layout {
            guard let host = chrome.rowItem as? ChatLoomWebpageHost else { return false }
            ChatLoomDrawnWebpage.track(token, item: host)
            guard ChatLoomDrawnWebpageMedia.add(layout, rect: frame, token: token, to: &chrome) else { return false }
            chrome.families.insert(.webpage)
            return true
        }
        guard let map = attached.map, let account else { return false }
        let size = frame.size
        let resource = MapSnapshotMediaResource(latitude: map.latitude, longitude: map.longitude, width: Int32(size.width) * 2, height: Int32(size.height) * 2, zoom: 15)
        let arguments = TransformImageArguments(corners: ImageCorners(radius: .cornerRadius), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets())
        let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)pollmap:\(token):\(map.latitude),\(map.longitude):\(ChatLoomDrawnWebpage.argumentsToken(arguments))",
                                              .transform(signal: { _ in chatMapSnapshotImage(account: account, resource: resource) }, arguments: arguments))
        guard chrome.element(.source("poll.media", name, frame, mode: "stretch")) else { return false }
        let pin = presentation.icons.chatMapPin
        let pinSize = pin.backingSize
        let pinFrame = CGRect(x: frame.minX + round((frame.width - pinSize.width) / 2), y: frame.minY + round((frame.height - pinSize.height) / 2),
                              width: pinSize.width, height: pinSize.height)
        guard chrome.element(generated("poll.media.pin", pin, pinFrame)) else { return false }
        chrome.anchor(PreviewSource.attachment.rawValue, frame)
        return true
    }

    static func addOptionMedia(_ media: Media, id: String, frame: CGRect, message: Message, account: Account, token: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let boundingSize = frame.size
        if let file = media as? TelegramMediaFile {
            if file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
                return chrome.element(ChatLoomDrawnWebpage.staticSticker(file, id: id, frame: frame, account: account, small: true))
            }
            guard file.isVideo else { return false }
            let reference = FileMediaReference.message(message: MessageReference(message), media: file)
            let arguments = TransformImageArguments(corners: ImageCorners(radius: optionMediaRadius), imageSize: file.dimensions?.size ?? boundingSize,
                                                    boundingSize: boundingSize, intrinsicInsets: NSEdgeInsets())
            let fileToken = ChatLoomDrawnWebpage.mediaToken(file.id) ?? "file"
            let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)pollopt:\(token):\(id):\(fileToken):\(ChatLoomDrawnWebpage.argumentsToken(arguments))",
                                                  .transform(signal: { scale in chatMessageVideo(account: account, fileReference: reference, scale: scale) }, arguments: arguments))
            return chrome.element(.source(id, name, frame, mode: "stretch"))
        } else if let image = media as? TelegramMediaImage {
            let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
            let arguments = TransformImageArguments(corners: ImageCorners(radius: optionMediaRadius),
                                                    imageSize: largestImageRepresentation(image.representations)?.dimensions.size ?? boundingSize,
                                                    boundingSize: boundingSize, intrinsicInsets: NSEdgeInsets())
            let imageToken = ChatLoomDrawnWebpage.mediaToken(image.imageId) ?? "img"
            let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)pollopt:\(token):\(id):\(imageToken):\(ChatLoomDrawnWebpage.argumentsToken(arguments))",
                                                  .transform(signal: { scale in
                                                      chatMessagePhoto(account: account, imageReference: reference, scale: scale, synchronousLoad: false, autoFetchFullSize: true)
                                                  }, arguments: arguments))
            return chrome.element(.source(id, name, frame, mode: "stretch"))
        } else if let map = media as? TelegramMediaMap {
            let resource = MapSnapshotMediaResource(latitude: map.latitude, longitude: map.longitude, width: Int32(boundingSize.width) * 2, height: Int32(boundingSize.height) * 2, zoom: 15)
            let arguments = TransformImageArguments(corners: ImageCorners(radius: optionMediaRadius), imageSize: boundingSize, boundingSize: boundingSize, intrinsicInsets: NSEdgeInsets())
            let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)pollopt:\(token):\(id):\(map.latitude),\(map.longitude):\(ChatLoomDrawnWebpage.argumentsToken(arguments))",
                                                  .transform(signal: { _ in chatMapSnapshotImage(account: account, resource: resource) }, arguments: arguments))
            return chrome.element(.source(id, name, frame, mode: "stretch"))
        }
        return false
    }

    static func solutionIcon(_ presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool) -> CGImage {
        let icons = presentation.icons
        guard isBubbled else { return icons.chat_quiz_explanation }
        return isIncoming ? icons.chat_quiz_explanation_bubble_incoming : icons.chat_quiz_explanation_bubble_outgoing
    }

    private static var explanationCloseIcons: [String: CGImage] = [:]

    static func explanationCloseIcon(_ color: NSColor) -> CGImage {
        let key = "\(color.argb)|\(System.backingScale)"
        if let cached = explanationCloseIcons[key] { return cached }
        if explanationCloseIcons.count >= 16 { explanationCloseIcons.removeAll(keepingCapacity: true) }
        let image = TelegramThemeHooks.shared.image(.iconBrowserCloseTab).precomposed(color)
        explanationCloseIcons[key] = image
        return image
    }

    static func addExplanation(_ explanation: Explanation, frame: CGRect, message: Message, scale: CGFloat, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let activity = explanation.activity
        guard ChatLoomDrawnChrome.valid(frame) else { return false }
        if let webpage = explanation.webpage {
            guard let host = chrome.rowItem as? ChatLoomWebpageHost,
                  ChatLoomDrawnWebpage.add(webpage, frame: frame, message: message, host: host, scale: scale, to: &chrome) else { return false }
            chrome.families.insert(.webpage)
        } else if let text = explanation.text {
            guard let bar = ChatLoomReplyBar.image(colors: activity, size: NSMakeSize(3, frame.height), scale: scale),
                  chrome.element(.barBox("poll.explanation", frame, color: activity.main.withAlphaComponent(0.1), radius: .cornerRadius, bar: bar,
                                         barFrame: CGRect(x: 0, y: 0, width: 3, height: frame.height))) else { return false }
            chrome.anchor("poll:explanation", frame)
            let textOrigin = CGPoint(x: frame.minX + explanationTextInset.x, y: frame.minY + explanationTextInset.y)
            guard addText("pex", text, at: textOrigin, shimmering: false, to: &chrome) else { return false }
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

    enum PreviewSource: String {
        case attachment = "poll:media"
        case explanation = "poll:explanation:media"

        func allowsPreview(messageSpoiler: Bool, sensitive: Bool, attachment: ChatMediaLayoutParameters?, explanation: ChatMediaLayoutParameters?) -> Bool {
            guard let parameters = self == .attachment ? attachment : explanation else { return false }
            return !ChatLoomDrawnPoll.isSpoiler(messageSpoiler: messageSpoiler, parameters: parameters, sensitive: sensitive)
        }
    }

    static func requiresSensitiveCover(_ message: Message, context: any AccountContextProtocol) -> Bool {
        message.isSensitiveContent(platform: "ios", contentSettings: context.contentSettings) && !context.contentConfig.sensitiveContentEnabled
    }

    static func isSpoiler(_ message: Message, parameters: ChatMediaLayoutParameters?, context: any AccountContextProtocol) -> Bool {
        isSpoiler(messageSpoiler: message.isMediaSpoilered, parameters: parameters, sensitive: requiresSensitiveCover(message, context: context))
    }

    private static func isSpoiler(messageSpoiler: Bool, parameters: ChatMediaLayoutParameters?, sensitive: Bool) -> Bool {
        (messageSpoiler || parameters?.forceSpoiler == true || sensitive) && parameters?.isRevealed == false
    }

    static func statusFrame(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX + round((frame.width - statusSide) / 2), y: frame.minY + round((frame.height - statusSide) / 2), width: statusSide, height: statusSide)
    }

    static func nativeFileElement(id: String, source: String, frame: CGRect, covered: Bool) -> ChatLoomDrawnElement {
        .media(covered ? "\(id).covered" : id, kind: mediaKind, argument: source == "attached" ? "attached" : "explnode", frame)
    }

    static func percentFrames(_ id: String, from: Int, to: Int, incoming: Bool, bubbled: Bool, presentation: TelegramPresentationTheme, frame: CGRect) -> ChatLoomDrawnElement {
        let duration = springDuration / 2
        let images = presentation.chat.pollPercentAnimatedIcons(incoming, bubbled, from: CGFloat(from), to: CGFloat(to), duration: duration)
        var spans: [(image: CGImage, start: Int, end: Int)] = []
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

    static func addOption(_ option: ChatLoomPollOption, rect: CGRect, message: Message, account: Account?, token: String, now: CFAbsoluteTime, scale: CGFloat,
                          to chrome: inout ChatLoomDrawnChrome) -> Bool {
        func pixel(_ value: CGFloat) -> CGFloat { floorToScreenPixels(scale, value) }
        let optionKey = option.identifier.base64EncodedString()
        let id = "poll.o\(optionKey)"
        let h = rect.height
        let w = rect.width
        let presentation = option.presentation
        let incoming = option.isIncoming
        let bubbled = option.isBubbled
        let left = option.leftOptionInset
        let icons = presentation.icons

        let name = option.nameText
        let namePoint = CGPoint(x: rect.minX + left, y: rect.minY + round((h - name.layoutSize.height) / 2))
        guard addText("\(id).n", name, at: namePoint, shimmering: option.isTranslateLoading, to: &chrome) else { return false }

        let progressY = h - progressHeight
        let progressRightInset = option.anyOptionHasMedia ? optionMediaSize + optionMediaGap + optionInset : optionInset
        let progressWidth = w - left - progressRightInset
        let shown: CGFloat = option.percent == nil ? 0 : 1

        let votedColor: NSColor
        if option.isSelected, let isCorrect = option.isCorrect {
            votedColor = isCorrect ? presentation.chat.greenUI(incoming, bubbled) : presentation.chat.redUI(incoming, bubbled)
        } else {
            votedColor = presentation.chat.activityColor(incoming, bubbled)
        }
        let trackColor = !incoming && bubbled ? votedColor.withAlphaComponent(0.2) : presentation.chat.grayText(incoming, bubbled).withAlphaComponent(0.2)

        let borderRect = CGRect(x: rect.minX + left, y: rect.minY + progressY - .borderSize + progressHeight, width: w - left - optionInset, height: .borderSize)
        let progressRect = CGRect(x: rect.minX + left, y: rect.minY + progressY, width: progressWidth, height: progressHeight)
        let progress = CGFloat(option.percent ?? 0)
        let fillWidth = option.percent == nil ? 0 : pixel(max(progressWidth * min(progress.isNaN ? 1 : progress, 1), progressHeight))

        let selectedImage: CGImage?
        if option.isSelected && !option.hideResults {
            if option.isQuiz, let isCorrect = option.isCorrect {
                selectedImage = isCorrect ? presentation.chat.pollSelectedCorrect(incoming, bubbled, icons: icons) : presentation.chat.pollSelectedIncorrect(incoming, bubbled, icons: icons)
            } else {
                selectedImage = option.isMultipleChoice ? presentation.chat.pollSquareSelected(incoming, bubbled, icons: icons) : presentation.chat.pollSelected(incoming, bubbled, icons: icons)
            }
        } else if option.isQuiz, option.isCorrect == true {
            selectedImage = option.isMultipleChoice ? presentation.chat.pollSquareSelected(incoming, bubbled, icons: icons) : presentation.chat.pollSelected(incoming, bubbled, icons: icons)
        } else {
            selectedImage = nil
        }
        let poppedImage = selectedImage ?? (option.isMultipleChoice ? presentation.chat.pollSquareSelected(incoming, bubbled, icons: icons) : presentation.chat.pollSelected(incoming, bubbled, icons: icons))
        let selectedFrame = CGRect(x: rect.minX + left - selectedSize - 4, y: rect.minY + pixel(progressY + progressHeight / 2 - selectedSize / 2),
                                   width: selectedSize, height: selectedSize)

        let percentFrame = CGRect(x: rect.minX + left - percentSize.width - spaceBetweenTexts, y: namePoint.y + 1, width: percentSize.width, height: percentSize.height)
        let percentValue = Int(option.realPercent)
        let animation = option.percent == nil ? nil : percentAnimation("\(token).\(optionKey)", value: percentValue, now: now)

        let selection: CGImage?
        if option.percent != nil || option.isLoading {
            selection = nil
        } else if option.hideResults {
            selection = option.isSelected ? (option.isMultipleChoice ? presentation.chat.pollSquareSelection(incoming, bubbled, icons: icons) : presentation.chat.pollSelection(incoming, bubbled, icons: icons)) : nil
        } else if option.isMultipleSelected {
            selection = option.isMultipleChoice ? presentation.chat.pollSquareSelection(incoming, bubbled, icons: icons) : presentation.chat.pollSelection(incoming, bubbled, icons: icons)
        } else {
            selection = option.isMultipleChoice ? presentation.chat.pollSquareUnselected(incoming, bubbled, icons: icons) : presentation.chat.pollOptionUnselectedImage(incoming, bubbled, icons: icons)
        }
        let shownSelection = selection ?? (option.isMultipleChoice ? presentation.chat.pollSquareUnselected(incoming, bubbled, icons: icons) : presentation.chat.pollOptionUnselectedImage(incoming, bubbled, icons: icons))
        let selectionSize = shownSelection.backingSize
        let selectionFrame = CGRect(x: rect.minX + optionInset, y: rect.minY + round((h - selectionSize.height) / 2), width: selectionSize.width, height: selectionSize.height)

        var fields: [String: Value] = [
            "bx": ChatLoomDrawnRecord.number(borderRect.minX), "by": ChatLoomDrawnRecord.number(borderRect.minY),
            "bw": ChatLoomDrawnRecord.number(borderRect.width), "bh": ChatLoomDrawnRecord.number(borderRect.height),
            "bc": ChatLoomDrawnRecord.color(presentation.chat.pollOptionBorder(incoming, bubbled)),
            "tx": ChatLoomDrawnRecord.number(progressRect.minX), "ty": ChatLoomDrawnRecord.number(progressRect.minY),
            "tw": ChatLoomDrawnRecord.number(progressRect.width), "th": ChatLoomDrawnRecord.number(progressRect.height),
            "tc": ChatLoomDrawnRecord.color(trackColor), "fc": ChatLoomDrawnRecord.color(votedColor), "fw": ChatLoomDrawnRecord.number(fillWidth),
            "s": ChatLoomDrawnRecord.number(shown),
            "px": ChatLoomDrawnRecord.number(selectedFrame.minX), "py": ChatLoomDrawnRecord.number(selectedFrame.minY),
            "pn": .string(ChatLoomDrawnGeneratedImages.name(poppedImage)),
            "pa": .double(selectedImage == nil ? 0 : 1), "sc": .double(selectedImage == nil ? 0.2 : 1),
            "qx": ChatLoomDrawnRecord.number(percentFrame.minX), "qy": ChatLoomDrawnRecord.number(percentFrame.minY),
            "sx": ChatLoomDrawnRecord.number(selectionFrame.minX), "sy": ChatLoomDrawnRecord.number(selectionFrame.minY),
            "sw": ChatLoomDrawnRecord.number(selectionFrame.width), "sh": ChatLoomDrawnRecord.number(selectionFrame.height),
            "sn": .string(ChatLoomDrawnGeneratedImages.name(shownSelection)), "sa": .double(selection == nil ? 0 : 1)
        ]
        if let animation {
            let frames = percentFrames("\(id).percentCount", from: animation.from, to: animation.to, incoming: incoming, bubbled: bubbled,
                                       presentation: presentation, frame: percentFrame)
            fields["qf"] = frames.extra["fr"] ?? .list([])
        } else {
            let image = option.percent == nil ? presentation.chat.pollPercentAnimatedIcon(incoming, bubbled, value: 0) : (option.percentImage ?? presentation.chat.pollPercentAnimatedIcon(incoming, bubbled, value: percentValue))
            fields["qn"] = .string(ChatLoomDrawnGeneratedImages.name(image))
        }
        if option.percent == nil, option.isLoading {
            fields["nx"] = ChatLoomDrawnRecord.number(rect.minX + optionInset)
            fields["ny"] = ChatLoomDrawnRecord.number(rect.minY + round((h - spinnerSize) / 2))
            fields["nc"] = ChatLoomDrawnRecord.color(presentation.chat.activityColor(incoming, bubbled))
        }
        guard chrome.element(custom(optionKind, id: id, frame: rect, extra: fields)) else { return false }

        if let media = option.media, let account {
            let mediaFrame = CGRect(x: rect.minX + w - optionMediaSize - optionInset, y: rect.minY + pixel((h - optionMediaSize) / 2), width: optionMediaSize, height: optionMediaSize)
            if addOptionMedia(media, id: "\(id).media", frame: mediaFrame, message: message, account: account, token: token, to: &chrome) {
                chrome.anchor(optionAnchor(option.identifier) + ":media", mediaFrame)
            }
        }
        var rightEdge = w - optionInset
        if option.anyOptionHasMedia { rightEdge -= optionMediaSize }
        let voters = option.recentVoters.compactMap { message.peers[$0] }
        if !voters.isEmpty {
            if option.anyOptionHasMedia { rightEdge -= optionMediaGap }
            let stackWidth = avatarStackWidth(voters.count)
            let point = CGPoint(x: rect.minX + rightEdge - stackWidth, y: rect.minY + pixel((h - avatarSize) / 2))
            guard addAvatars(voters, at: point, id: "\(id).voters", message: message, to: &chrome) else { return false }
            chrome.anchor(optionAnchor(option.identifier) + ":voters", CGRect(x: point.x, y: point.y, width: stackWidth, height: avatarSize))
            rightEdge -= stackWidth + 4
        }

        if let count = option.voteCountText {
            let x = min(left + progressWidth, rightEdge) - count.layoutSize.width
            let y = pixel((h - count.layoutSize.height) / 2) + 3
            guard addText("\(id).c", count, at: CGPoint(x: rect.minX + x, y: rect.minY + y), shimmering: false, to: &chrome) else { return false }
        }
        return true
    }

    static func corpusMedia(_ i: Int32, chat: PeerId) -> [Media] {
        func option(_ text: String, _ tag: UInt8) -> TelegramMediaPollOption {
            TelegramMediaPollOption(text: text, entities: [], opaqueIdentifier: Data([tag]), date: nil, addedBy: nil)
        }
        func voters(_ tag: UInt8, count: Int32, selected: Bool = false, correct: Bool = false) -> TelegramMediaPollOptionVoters {
            TelegramMediaPollOptionVoters(selected: selected, opaqueIdentifier: Data([tag]), count: count, isCorrect: correct)
        }
        let options = [option("Red", 0), option("Green", 1), option("Blue, a longer answer that wraps onto a second line of the option", 2)]
        let id = MediaId(namespace: Namespaces.Media.CloudPoll, id: Int64(9_000_000) + Int64(i))
        let counts: [Int32] = [12, 30, 7]
        let total = counts.reduce(0, +)
        let poll: TelegramMediaPoll
        switch Int(i) % 6 {
        case 0:
            poll = TelegramMediaPoll(pollId: id, publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Open poll \(i)", textEntities: [],
                                     options: options, correctAnswers: nil,
                                     results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                                     isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        case 1:
            poll = TelegramMediaPoll(pollId: id, publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Voted poll \(i)", textEntities: [],
                                     options: options, correctAnswers: nil,
                                     results: TelegramMediaPollResults(voters: [voters(0, count: counts[0]), voters(1, count: counts[1], selected: true), voters(2, count: counts[2])],
                                                                       totalVoters: total, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                                     isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        case 2:
            poll = TelegramMediaPoll(pollId: id, publicity: .anonymous, kind: .poll(multipleAnswers: true), text: "Multiple choice \(i)", textEntities: [],
                                     options: options, correctAnswers: nil,
                                     results: TelegramMediaPollResults(voters: nil, totalVoters: 4, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                                     isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        case 3:
            poll = TelegramMediaPoll(pollId: id, publicity: .anonymous, kind: .quiz(multipleAnswers: false), text: "Quiz answered right \(i)", textEntities: [],
                                     options: options, correctAnswers: [Data([1])],
                                     results: TelegramMediaPollResults(voters: [voters(0, count: counts[0]), voters(1, count: counts[1], selected: true, correct: true), voters(2, count: counts[2])],
                                                                       totalVoters: total, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                                     isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        case 4:
            poll = TelegramMediaPoll(pollId: id, publicity: .anonymous, kind: .quiz(multipleAnswers: false), text: "Quiz answered wrong \(i)", textEntities: [],
                                     options: options, correctAnswers: [Data([1])],
                                     results: TelegramMediaPollResults(voters: [voters(0, count: counts[0], selected: true), voters(1, count: counts[1], correct: true), voters(2, count: counts[2])],
                                                                       totalVoters: total, recentVoters: [], solution: TelegramMediaPollResults.Solution(text: "Green is right", entities: []),
                                                                       hasUnseenVotes: nil, canViewStats: false),
                                     isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        default:
            poll = TelegramMediaPoll(pollId: id, publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Closed poll \(i)", textEntities: [],
                                     options: options, correctAnswers: nil,
                                     results: TelegramMediaPollResults(voters: [voters(0, count: counts[0]), voters(1, count: counts[1]), voters(2, count: counts[2])],
                                                                       totalVoters: total, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                                     isClosed: true, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        }
        return [poll]
    }
}
