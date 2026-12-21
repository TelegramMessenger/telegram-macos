import TelegramMedia
import ChatCore
import ChatDrawnRows
import Postbox
import SwiftSignalKit
import LoomAppKit; import TelegramTheme; import FoundationUtils
import TelegramContext
import TelegramCore

public extension ChatCompactEventLogServiceItem {
    func drawn(width: CGFloat) -> ChatLoomDrawnService? {
        guard width.isFinite, width > 0, oldWidth == width else { return nil }
        var result = ChatLoomDrawnService(kind: .service)
        if let rect = frames.text {
            guard ChatLoomDrawnRecord.measured(text.label) != nil, ChatLoomDrawnRecord.validRect(rect) else { return nil }
            result.layers.append(.text("s", text.label, rect.origin))
            result.regions.append((.text, rect))
        }
        if let rect = frames.image {
            result.layers.append(.asset(.photo, rect))
            result.regions.append((.photo, rect))
        }
        if let block, let avatar = frames.avatar {
            result.layers.append(.asset(.logAvatar, avatar))
            result.regions.append((.logAvatar, avatar))
            for (suffix, layout, origin) in [("n", block.name.label, frames.name), ("d", block.date.label, frames.date), ("c", block.content.label, frames.content)] {
                guard layout.layoutSize.height > 0 else { continue }
                guard ChatLoomDrawnRecord.measured(layout) != nil else { return nil }
                result.layers.append(.text(suffix, layout, origin))
                if suffix != "d" { result.regions.append((.text, CGRect(origin: origin, size: layout.layoutSize))) }
            }
            if let panel = block.panel, let rect = frames.panel {
                guard ChatLoomDrawnRecord.validRect(rect) else { return nil }
                result.layers.append(.fill(CGRect(x: rect.minX, y: rect.minY, width: 2, height: rect.height), presentation.colors.accent, radius: 1))
                for (suffix, layout, origin) in [("ph", panel.header.label, frames.panelHeader), ("pc", panel.content.label, frames.panelContent)] {
                    guard layout.layoutSize.height > 0 else { continue }
                    guard ChatLoomDrawnRecord.measured(layout) != nil else { return nil }
                    result.layers.append(.text(suffix, layout, origin))
                    result.regions.append((.text, CGRect(origin: origin, size: layout.layoutSize)))
                }
            }
        }
        return result
    }
}

public extension ChatLoomDrawnCard {
    static func assistantWidget(_ item: ChatCompactAssistantWidgetItem, width: CGFloat, height: CGFloat, env: Env) -> Self? {
        guard item.cardSize.width > 0, item.cardSize.height > 0 else { return nil }
        let colors = item.presentation.colors
        var card = Self(kind: .assistantWidget, families: .activityRows)
        card.open("row", frame: CGRect(x: 0, y: 0, width: width, height: height))
        if let caption = item.caption {
            card.add(.text(caption, CGPoint(x: ChatCompactAssistantWidgetItem.inset, y: ChatCompactAssistantWidgetItem.verticalInset)))
            card.role(caption, .body, selectable: true)
        }
        let frame = CGRect(origin: CGPoint(x: ChatCompactAssistantWidgetItem.inset, y: item.cardTop), size: item.cardSize)
        let bounds = CGRect(origin: .zero, size: item.cardSize)
        card.open("widget", frame: frame, radius: 10, clips: true)
        switch item.content {
        case let .html(image, _):
            card.add(.picture(image, bounds, flipped: false))
        case let .card(model):
            if model.clock?.isRunning == true, let state = env.state {
                let listStorage = state.listStorage
                let key = env.key
                state.observe(key, "assistantWidget.clock", signal: {
                    ChatLoomDrawnActivityClock.ticks(while: { [weak listStorage] in
                        guard let listStorage else { return false }
                        return (ChatCompactRowsHooks.shared.historyListItem(listStorage, key) as? ChatCompactAssistantWidgetItem)?.hasRunningClock == true
                    })
                })
            }
            card.add(.fill(bounds, colors.grayBackground, radius: 10))
            if let preview = item.photoPreview {
                let size = preview.frame.size
                let arguments = TransformImageArguments(corners: LoomImageOptions(radius: 6), imageSize: size, boundingSize: size)
                let account = item.chatInteraction.interactionContext.account
                let reference = ImageMediaReference.message(message: MessageReference(item.message), media: preview.image)
                let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)draft:\(preview.image.imageId.id):\(ChatLoomDrawnWebpage.argumentsToken(arguments))", .transform(signal: { scale in
                    chatMessagePhoto(account: account, imageReference: reference, scale: scale, autoFetchFullSize: true)
                }, arguments: arguments))
                card.add(.imageSource(name, preview.frame))
            }
            let dot = CGRect(x: 10, y: 10, width: 18, height: 18)
            card.add(.fill(dot, colors.text, radius: 9))
            if let badge = item.badge {
                card.add(.text(badge, ActivityGeometry.centered(badge.layoutSize, in: dot)))
            }
            if let clock = model.clock, let layout = item.clockText(clock) {
                card.add(.text(layout, CGPoint(x: bounds.width - layout.layoutSize.width - 10, y: 10)))
            }
            for (text, origin) in item.texts {
                card.add(.text(text, origin))
                card.role(text, .body, selectable: true)
            }
            for (index, button) in item.buttons.enumerated() {
                card.add(.fill(button.frame, colors.grayForeground, radius: 7))
                card.add(.text(button.title, ActivityGeometry.centered(button.title.layoutSize, in: button.frame)))
                if button.enabled {
                    let region = "button.\(index)"
                    card.add(.hover(button.frame, color: colors.accent.withAlphaComponent(0.10), radius: 7, tooltip: nil))
                    card.add(.tap(button.frame, region))
                    card.region(region, button.frame)
                }
            }
        }
        return card
    }

    static func performAssistantWidget(_ region: String, item: ChatCompactAssistantWidgetItem) -> Bool {
        guard region.hasPrefix("button."), let index = Int(region.dropFirst(7)),
              item.buttons.indices.contains(index), item.buttons[index].enabled else { return false }
        item.buttons[index].invoke()
        return true
    }
}

extension ChatCompactAttachmentParameters: ChatDrawnAttachmentParameters {
    public var drawnVoiceTranscription: ChatMediaVoiceLayoutParameters.TranscribeData? { voice?.transcription }
    public var drawnWaveformWidth: CGFloat? { waveformWidth }
    public var drawnFileThumb: CGImage? { fileThumb }
    public func drawnTranscribeVoice() { voice?.transcribe() }
    public func drawnShowVoicePlayer(_ controller: APController) { voice?.showPlayer(controller) }
}

extension ChatCompactMediaAudioItem: ChatDrawnRoundAudioRow {
    public var drawnRoundMediaSize: CGSize { geometry.media.size }
}

extension ChatCompactStickerItem: ChatDrawnStaticStickerRow, ChatDrawnStickerMediaRow {
    public var drawnStaticStickerFile: TelegramMediaFile? { staticSticker }
    public var drawnStaticStickerContext: any AccountContextProtocol { context }
    public var drawnStaticStickerMessage: Message? { message }
    public var drawnStaticStickerContentFrame: CGRect { geometry.content }
    public var drawnStickerPlays: Bool { media != nil && staticSticker == nil && !isLockdownPlaceholder }
}

extension ChatCompactCaption.Layout: ChatDrawnFoldedCaption {}
extension ChatCompactMediaGeometry: ChatDrawnVisualGeometry {}
extension ChatCompactAttachmentItem: ChatDrawnAudioRow {}
extension ChatCompactMediaAudioItem: ChatDrawnAudioRow {}

extension ChatCompactEventLogServiceItem: ChatDrawnEventLogServiceRow {
    public var drawnEventLogContext: any AccountContextProtocol { context }
    public var drawnEventLogImage: TelegramMediaImage? { image }
    public var drawnEventLogAvatarPeer: Peer? { block?.peer }
    public func drawnEventLogPhotoSignal(scale: CGFloat) -> Signal<ImageDataTransformation, NoError> {
        photoSignal(scale: scale) ?? .complete()
    }
}

public extension ChatLoomDrawnAudio {
    internal static func compact(_ row: any ChatCompactMediaChromeRow & ChatCompactListRow,
                                 kind: Kind, live: ChatLoomDrawnAudioLive?, content: CGRect, backdrop: ChatLoomBubbleBackdrop?, stamp: CGRect,
                                 header: ChatCompactChrome.List.Header?, appendBubbleChrome: (inout ChatLoomDrawnRowChrome) -> Void = { _ in }) -> Self? {
        guard let fill = ChatLoomOutgoingFill.resolve(outgoing: backdrop != nil && !row.isIncoming, interaction: row.chatInteraction, presentation: row.presentation) else { return nil }
        var result = Self(kind: kind, item: row, live: live,
                          backdrop: backdrop, fillMode: fill.mode, content: content)
        var chrome: ChatLoomDrawnRowChrome
        if let list = row.listChrome {
            chrome = list.drawing(row: row, header: header, stamp: stamp)
        } else {
            chrome = row.drawnMediaChrome
            appendBubbleChrome(&chrome)
        }
        result.chrome = chrome
        result.stampFrame = stamp
        result.families = kind.family.union(chrome.families)
        if kind == .file { result.families.insert(.links) }
        if fill.isGradient { result.families.insert(.gradient) }
        return result
    }

    internal mutating func addReactions(_ frame: CGRect?) -> Bool {
        guard let frame else { return true }
        guard ChatLoomTextBubble.valid(frame) else { return false }
        families.insert(.reactions)
        regions.append((.reactions, frame))
        return true
    }

    internal mutating func addSingleTrack(_ item: ChatHistoryMessageRow, message: Message, file: TelegramMediaFile, parameters: ChatMediaLayoutParameters) {
        tracks = [(slot: "", kind: kind, message: message, file: file, parameters: parameters)]
        if let live {
            body["l"] = .record(live.initial(kind: kind, parameters: parameters, item: item, message: message, file: file))
        }
    }

    mutating func addCaption(_ suffix: String, host: ChatHostSelectableText?, layout: ChatCompactCaption.Layout, frame: CGRect) -> Bool {
        guard ChatLoomDrawnRecord.validRect(frame) else { return false }
        if let host {
            guard add(suffix, host, at: frame.origin) != nil else { return false }
        } else {
            entries += layout.parts(origin: frame.origin, prefix: suffix + "-").map {
                .init(suffix: $0.suffix, text: $0.text, placed: true)
            }
        }
        mediaRegions.append((.caption, frame))
        if !layout.families.isEmpty {
            let runs = layout.runs(origin: frame.origin, prefix: suffix + "-", unfoldedPart: suffix)
            textRuns += runs
            regions += runs.map { (region: $0.region, frame: $0.frame) }
            families.formUnion(layout.families)
        }
        return true
    }

    mutating func addMarkup(_ markup: ChatCompactChrome.Markup, origin: CGPoint, outer: CGFloat) {
        var extras = ChatLoomTextBubble.Extras()
        var families = self.families
        guard ChatCompactChrome.addMarkup(markup, origin: origin, outer: outer, families: &families, extras: &extras, pressable: true) else { return }
        self.families = families
        inlineKeyboard = (buttons: extras.rich, textSuffixes: extras.parts.map(\.suffix), anchors: extras.anchors)
        entries += extras.parts.map { Entry(suffix: $0.suffix, text: $0.text, placed: false) }
    }
}

public extension ChatLoomDrawnChrome {
    static func compact(row: ChatHistoryMessageRow, textOffset: CGFloat, mask: (CGImage, NSEdgeInsets)?, geometry: ChatCompactCardGeometry,
                        date: ChatHostSelectableText?, state stateIcon: CGImage?, read readIcon: CGImage?, family: ChatLoomBubbleFamilies,
                        share: ChatLoomDrawnRowChrome.Button?, comments: ChatLoomDrawnRowChrome.Comments?, listCommentsWidth: CGFloat,
                        header: ChatCompactChrome.List.Header?, avatar: ChatCompactChrome.FilledAvatar?, delivery: ChatCompactChrome.Delivery?) -> Self? {
        let interaction = row.chatInteraction
        let width = geometry.rowWidth
        guard width.isFinite, width > 0, !interaction.isMemberTagPreview else { return nil }
        let right = geometry.rightFrames
        guard date == nil || right?.date != nil else { return nil }
        let presentation = row.presentation
        var families = family
        let list = row as? any ChatCompactListRow
        let backdrop: ChatLoomBubbleBackdrop?
        if let mask {
            backdrop = ChatLoomBubbleBackdrop.make(mask: mask.0, insets: mask.1, frame: geometry.bubbleFrame,
                                                    incoming: row.isIncoming, presentation: presentation)
        } else {
            backdrop = ChatLoomBubbleBackdrop.list(width: width, height: geometry.height)
        }
        guard let backdrop, let outgoingFill = ChatLoomOutgoingFill.resolve(outgoing: row.isBubbled && !row.isIncoming, interaction: interaction, presentation: presentation) else { return nil }
        if outgoingFill.isGradient { families.insert(.gradient) }
        let frame = backdrop.frame
        let stamp = geometry.stampFrame.offsetBy(dx: list?.listStampShift ?? 0, dy: 0)
        let timeFrame = right?.date?.offsetBy(dx: stamp.minX, dy: stamp.minY)
        guard valid(frame), timeFrame.map(valid) ?? true else { return nil }
        var rowChrome = list.flatMap { $0.listChrome?.drawing(row: $0, header: header, stamp: stamp) }
            ?? ChatLoomDrawnRowChrome(families: interaction.peerId.namespace == Namespaces.Peer.SecretChat ? [.secret] : [], account: row.context.account, stamp: stamp)
        delivery?.append(to: &rowChrome)
        if let share = share {
            rowChrome.share = share
            rowChrome.regions.append((.share, share.frame))
            rowChrome.families.insert(.share)
        }
        if let comments = comments {
            if mask == nil {
                let height = ChatCompactChrome.Comments.height
                let content = geometry.contentFrame
                guard rowChrome.addComments(comments, frame: CGRect(x: content.minX, y: geometry.height - 2 - height,
                                                                    width: max(content.width, listCommentsWidth + 10), height: height)) else { return nil }
            } else {
                guard rowChrome.addComments(comments, bubble: frame, incoming: row.isIncoming) else { return nil }
            }
        }
        if let avatar = avatar {
            guard ChatCompactChrome.addFilledAvatar(avatar, to: &rowChrome) else { return nil }
        }
        families.formUnion(rowChrome.families)
        var time: ChatLoomTextBubble.Text?
        if let date = date, let timeFrame {
            time = ChatLoomTextBubble.Text(date, drawingSize: date.layoutSize, origin: timeFrame.origin)
        }
        func check(_ image: CGImage?, at rect: CGRect?) -> ChatLoomTextBubble.Check? {
            guard let image, let rect else { return nil }
            return ChatLoomTextBubble.Check(image: image, frame: rect.offsetBy(dx: stamp.minX, dy: stamp.minY))
        }
        let state = check(stateIcon, at: right?.state)
        let read = check(readIcon, at: right?.read)
        guard [state, read].compactMap({ $0 }).allSatisfy({ valid($0.frame) }) else { return nil }
        var chrome = Self(rowItem: row, rowContext: row.context, width: width, textOffset: textOffset, backdrop: backdrop, content: geometry.contentFrame, stamp: stamp,
                          time: time, edit: nil, state: state, read: read, fillMode: outgoingFill.mode, families: families)
        chrome.rowChrome = rowChrome.isEmpty ? nil : rowChrome
        chrome.extras.regions += rowChrome.regions
        if let header = header {
            chrome.heads.append(.init(frame: header.frame, layout: header.author, role: .name, selectable: false))
        }
        return chrome
    }
}
