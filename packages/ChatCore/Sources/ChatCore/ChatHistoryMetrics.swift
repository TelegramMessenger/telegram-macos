import Foundation
import ChatHistoryModel
import InputDataUI
import LoomCore
import SwiftSignalKit
import TelegramTheme

public struct ChatHistoryMetrics: Equatable {
    public let historyInset, rowTopOffset, rowTightTop: CGFloat
    public let bubblePadding, bubbleMaxWidth: CGFloat
    public let avatarColumn: CGFloat
    public let historyWideWidth, historyColumn: CGFloat
    let adminBadgeInset, adminBadgeTrailingInset: CGFloat
    public let plainAdminBadgeGap: CGFloat
    public let plainAdminBadgeStatusOverlap: CGFloat
    public let centeredThreadTailInset: CGFloat
    let timestampBottomInset: CGFloat
    let timestampBareOverlayInset: CGFloat
    let timestampVideoBottomInset: CGFloat
    let timestampOverlayTrailingOffset: CGFloat
    let timestampOverlayBottomOffset: CGFloat
    let timestampOverlayMinimumX: CGFloat
    let timestampTranscriptionGap: CGFloat
    let timestampIncomingVideoTrailingInset: CGFloat
    public let forwardHeaderAccent: CGFloat
    public let reactionFileTint: CGFloat
    public let bubbleGap, bubbleGroupGap: CGFloat
    public let avatarSize: CGFloat
    public let avatarLeft, avatarLift: CGFloat
    public let fileButton: CGFloat
    public let fileButtonGap: CGFloat
    public let wideAvatars: CGFloat
    public let textLayout: Value
    public let pollLayout: Value
    public let pollMaxWidth: CGFloat
    public let pollAnswerLeading: CGFloat
    public let pollBarHeight: CGFloat
    public let pollVoterSize: CGFloat
    public let pollVoterStep: CGFloat
    public let pollMediaHeight: CGFloat
    public let mediaLayout: Value
    public let mediaCornerInset: CGFloat
    public let mediaMaxSize: CGFloat
    public let stickerSize: CGFloat
    public let roundVideoSize: CGFloat
    public let commentsHeight: CGFloat
    public let comments: Value
    public let groupWindow: CGFloat
    public let groupRoundVideos: CGFloat
    public let selectionCheckBottom, selectionCheckOffset: CGFloat
    public let serviceTopicInset, serviceVerticalTopicOffset: CGFloat
    public let datePillMaximumWidthInset, datePillVerticalTopicWidthInset: CGFloat
    public let servicePillHorizontalInset, servicePillVerticalInset: CGFloat
    public let dateCounterGap, dateRowHeight, datePillTop, datePillBottomInset: CGFloat
    public let datePillFullWidth, datePillFullDate: Bool
    public let topicTitleWidthInset: CGFloat
    public let forumTopicPillHeight: CGFloat
    public let peerTopicPillHeight: CGFloat
    public let forumTopicVerticalPadding: CGFloat
    public let peerTopicVerticalPadding: CGFloat
    public let topicIconSize: CGFloat
    public let topicIconOffset: CGFloat
    public let topicTitleGap: CGFloat
    public let topicChevronGap: CGFloat
    public let topicChevronRise: CGFloat
    public let topicLineHeight: CGFloat
    let unreadRowHeight: CGFloat
    public let unreadHorizontalInset: CGFloat
    public let unreadVerticalInset: CGFloat
    public let emptyPeerTextMaximumWidth: CGFloat
    public let emptyPeerTextWidthInset: CGFloat
    public let emptyPeerCardPadding: CGFloat
    public let emptyPeerCardRadius: CGFloat
    public let emptyPeerObstructionGap: CGFloat
    public let nameFontWeight: CGFloat?
    public let channelPostName: Bool
    public let replyLayout: Value
    public let replyLeadingInset: CGFloat
    public let replyTrailingInset: CGFloat
    public let replyVerticalInset: CGFloat
    public let replyMinimumHeight: CGFloat
    let header: Value
    public let service: Value
    public let userInfo: Value
    public let status: Value

    private static var source: LoomScreenSource { LoomScreenSource.bundled(id: "chat.history.metrics", bundle: ChatCoreBundle.bundle) }

    private struct InvalidMetric: Error, CustomStringConvertible { let name: String; var description: String { name } }

    private init(meta: LoomRecord, status builtInStatus: LoomRecord, tokens: Value) throws {
        var overrides = LoomRecord()
        if case let .record(record) = tokens { overrides = record }
        if let width = overrides["topicColumnWidth"]?.asFiniteDouble {
            overrides["serviceTopicInset"] = overrides["serviceTopicInset"] ?? .double(width)
            overrides["serviceVerticalTopicOffset"] = overrides["serviceVerticalTopicOffset"] ?? .double(width / 2)
        }
        var status = LoomRecord()
        for (name, value) in builtInStatus {
            guard let number = (overrides[name] ?? value).asDouble, number.isFinite else { throw InvalidMetric(name: name) }
            status[name] = .double(number)
        }
        self.status = .record(status)
        let row: LoomRecord
        if case let .record(record)? = meta["row"] { row = record } else { row = LoomRecord() }
        func measure(_ name: String) throws -> CGFloat {
            guard let value = (overrides[name] ?? row[name] ?? meta[name])?.asDouble, value.isFinite, value >= 0 else {
                throw InvalidMetric(name: name)
            }
            return CGFloat(value)
        }

        var text = LoomRecord()
        for key in ["serviceTopicInset", "serviceVerticalTopicOffset", "historyInset", "historyWideWidth", "avatarColumn", "selectionCheckOffset", "bubblePadding", "bubbleMaxWidth", "mediaDateGap", "rowTightTop",
                    "rowTopOffset", "timestampBottomInset", "centeredThreadTailInset"] {
            text[key] = .double(try measure(key))
        }
        textLayout = .record(text)
        var poll = LoomRecord()
        for (key, _) in row where key.hasPrefix("poll") { poll[key] = .double(try measure(key)) }
        pollLayout = .record(poll)
        pollMaxWidth = try measure("pollMaxWidth")
        pollAnswerLeading = try measure("pollAnswerLeading")
        pollBarHeight = try measure("pollBarHeight")
        pollVoterSize = try measure("pollVoterSize")
        pollVoterStep = try measure("pollVoterStep")
        pollMediaHeight = try measure("pollMediaHeight")
        var media = status
        for key in ["mediaMaxSize", "videoMaxWidth", "photoBubbleMinimum", "photoMinimumHeight", "stickerSize", "roundVideoSize",
                    "mediaCornerInset", "mediaDateGap", "mediaCaptionGap", "mediaReactionGap", "albumMaxWidth", "albumMaxHeight",
                    "albumGap", "albumBareGap", "historyWideWidth", "rowTopOffset", "historyInset", "bubblePadding", "centeredThreadTailInset",
                    "timestampTranscriptionGap", "timestampIncomingVideoTrailingInset",
                    "timestampBottomInset", "timestampBareOverlayInset", "timestampOverlayMinimumX", "timestampOverlayTrailingOffset", "timestampOverlayBottomOffset"] {
            media[key] = .double(try measure(key))
        }
        for key in ["mediaOverlayInset", "mediaAdaptiveWidth"] { media[key] = overrides[key] }
        mediaLayout = .record(media)
        mediaCornerInset = try measure("mediaCornerInset")
        historyInset = try measure("historyInset")
        rowTopOffset = try measure("rowTopOffset")
        rowTightTop = try measure("rowTightTop")
        bubblePadding = try measure("bubblePadding")
        bubbleMaxWidth = try measure("bubbleMaxWidth")
        avatarColumn = try measure("avatarColumn")
        historyWideWidth = try measure("historyWideWidth")
        historyColumn = try measure("historyColumn")
        adminBadgeInset = try measure("adminBadgeInset")
        adminBadgeTrailingInset = try measure("adminBadgeTrailingInset")
        plainAdminBadgeGap = try measure("plainAdminBadgeGap")
        plainAdminBadgeStatusOverlap = try measure("plainAdminBadgeStatusOverlap")
        centeredThreadTailInset = try measure("centeredThreadTailInset")
        timestampBottomInset = try measure("timestampBottomInset")
        timestampBareOverlayInset = try measure("timestampBareOverlayInset")
        timestampVideoBottomInset = try measure("timestampVideoBottomInset")
        timestampOverlayTrailingOffset = try measure("timestampOverlayTrailingOffset")
        timestampOverlayBottomOffset = try measure("timestampOverlayBottomOffset")
        timestampOverlayMinimumX = try measure("timestampOverlayMinimumX")
        timestampTranscriptionGap = try measure("timestampTranscriptionGap")
        timestampIncomingVideoTrailingInset = try measure("timestampIncomingVideoTrailingInset")
        forwardHeaderAccent = try measure("forwardHeaderAccent")
        reactionFileTint = try measure("reactionFileTint")
        bubbleGap = try measure("bubbleGap")
        bubbleGroupGap = try measure("bubbleGroupGap")
        avatarSize = try measure("avatarSize")
        avatarLeft = try measure("avatarLeft")
        avatarLift = try measure("avatarLift")
        fileButton = try measure("fileButton")
        fileButtonGap = try measure("fileButtonGap")
        wideAvatars = try measure("wideAvatars")
        mediaMaxSize = try measure("mediaMaxSize")
        stickerSize = try measure("stickerSize")
        roundVideoSize = try measure("roundVideoSize")
        commentsHeight = try measure("commentsHeight")
        var comments = LoomRecord()
        for name in ["commentsAvatar", "commentsAvatarStep", "commentsAvatarCut"] {
            comments[name] = .double(Double(try measure(name)))
        }
        self.comments = .record(comments)
        groupWindow = try measure("groupWindow")
        groupRoundVideos = try measure("groupRoundVideos")
        selectionCheckBottom = try measure("selectionCheckBottom")
        selectionCheckOffset = try measure("selectionCheckOffset")
        serviceTopicInset = try measure("serviceTopicInset")
        serviceVerticalTopicOffset = try measure("serviceVerticalTopicOffset")
        datePillMaximumWidthInset = try measure("datePillMaximumWidthInset")
        datePillVerticalTopicWidthInset = try measure("datePillVerticalTopicWidthInset")
        servicePillHorizontalInset = try measure("servicePillHorizontalInset")
        servicePillVerticalInset = try measure("servicePillVerticalInset")
        dateCounterGap = try measure("dateCounterGap")
        dateRowHeight = try measure("dateRowHeight")
        datePillTop = try measure("datePillTop")
        datePillBottomInset = try overrides["datePillBottomInset"] == nil ? servicePillVerticalInset : measure("datePillBottomInset")
        datePillFullWidth = overrides["datePillFullWidth"]?.asDouble == 1
        datePillFullDate = overrides["datePillFullDate"]?.asDouble == 1
        topicTitleWidthInset = try measure("topicTitleWidthInset")
        forumTopicPillHeight = try measure("forumTopicPillHeight")
        peerTopicPillHeight = try measure("peerTopicPillHeight")
        forumTopicVerticalPadding = try measure("forumTopicVerticalPadding")
        peerTopicVerticalPadding = try measure("peerTopicVerticalPadding")
        topicIconSize = try measure("topicIconSize")
        topicIconOffset = try measure("topicIconOffset")
        topicTitleGap = try measure("topicTitleGap")
        topicChevronGap = try measure("topicChevronGap")
        topicChevronRise = try measure("topicChevronRise")
        topicLineHeight = try measure("topicLineHeight")
        unreadRowHeight = try measure("unreadRowHeight")
        unreadHorizontalInset = try measure("unreadHorizontalInset")
        unreadVerticalInset = try measure("unreadVerticalInset")
        emptyPeerTextMaximumWidth = try measure("emptyPeerTextMaximumWidth")
        emptyPeerTextWidthInset = try measure("emptyPeerTextWidthInset")
        emptyPeerCardPadding = try measure("emptyPeerCardPadding")
        emptyPeerCardRadius = try measure("emptyPeerCardRadius")
        emptyPeerObstructionGap = try measure("emptyPeerObstructionGap")
        channelPostName = overrides["channelPostName"]?.asDouble == 1
        nameFontWeight = overrides["nameFontWeight"]?.asDouble.flatMap { $0.isFinite ? CGFloat($0) : nil }
        var reply = LoomRecord()
        for (key, _) in row where key.hasPrefix("reply") { reply[key] = .double(try measure(key)) }
        for (key, _) in overrides where key.hasPrefix("reply") { reply[key] = .double(try measure(key)) }
        replyLayout = .record(reply)
        replyLeadingInset = try measure("replyLeadingInset")
        replyTrailingInset = try measure("replyTrailingInset")
        replyVerticalInset = try measure("replyVerticalInset")
        replyMinimumHeight = try measure("replyMinimumHeight")
        var header = LoomRecord()
        for name in ["commentsTextWidthInset", "commentsRowHeight", "historyHeaderFont", "newThreadTitleFont",
                     "repliesTopInset", "repliesBottomInset", "repliesHorizontalInset", "repliesMaximumWidth",
                     "repliesContentHorizontalInset", "repliesContentVerticalInset", "repliesCornerRadius",
                     "newThreadCardWidth", "newThreadContentInset", "newThreadVerticalSpace", "newThreadCardHeightInset",
                     "newThreadPhotoTopInset", "newThreadItemGap", "newThreadRadius", "servicePillHorizontalInset",
                     "bubbleEmptySpacerHeight", "plainEmptySpacerHeight", "unreadHorizontalInset", "unreadVerticalInset", "unreadRadius",
                     "servicePillVerticalInset", "historyColumn", "historyWideWidth", "serviceVerticalTopicOffset"] {
            header[name] = .double(try measure(name))
        }
        self.header = .record(header)
        var service = LoomRecord()
        for name in ["historyInset", "historyWideWidth", "historyColumn", "avatarColumn", "bubbleMaxWidth", "serviceBubbleInset",
                     "serviceActionInset", "serviceListInset", "serviceProfileInset", "serviceTopicInset", "serviceListWidth",
                     "serviceVerticalTopicOffset", "serviceReactionWidth", "serviceTextTop", "serviceWalletOverlap", "serviceWalletBottom"] {
            service[name] = .double(try measure(name))
        }
        self.service = .record(service)
        var userInfo = LoomRecord()
        for name in ["userInfoCardWidth", "userInfoCardHeightInset", "userInfoRowFooterSpace", "userInfoSectionInset",
                     "userInfoAttributeSpacing", "userInfoRadius", "userInfoTitleFont", "userInfoFont"] {
            userInfo[name] = .double(try measure(name))
        }
        self.userInfo = .record(userInfo)

        guard bubbleGap >= Self.bubbleRowMargins / 2, bubbleGroupGap >= Self.bubbleRowMargins / 2 else { throw InvalidMetric(name: "bubbleGap") }
        guard avatarSize > 0, fileButton > 0 else { throw InvalidMetric(name: "avatarSize") }
        guard commentsHeight > 0 else { throw InvalidMetric(name: "commentsHeight") }
    }

    private struct Snapshot {
        var meta: LoomRecord
        var status: LoomRecord
        var tokens: Value
        var metrics: ChatHistoryMetrics
    }

    private static func bundled() -> (meta: LoomRecord, status: LoomRecord, metrics: Self) {
        do {
            let meta = try source.bundledDocument().meta
            let status = ChatHistoryStatus.builtInMetrics(try ChatHistoryStatus.source.bundledDocument())
            return (meta, status, try Self(meta: meta, status: status, tokens: .record(LoomRecord())))
        } catch {
            preconditionFailure("Invalid bundled chat.history.metrics: \(error)")
        }
    }

    private static let snapshot: Atomic<Snapshot> = {
        let initial = bundled()
        let tokens = LoomSkinHost.chatTokens
        let metrics = (try? Self(meta: initial.meta, status: initial.status, tokens: tokens)) ?? initial.metrics
        return Atomic(value: Snapshot(meta: initial.meta, status: initial.status, tokens: tokens, metrics: metrics))
    }()
    private static let revisions = ValuePipe<Void>()

    private static func update(meta: LoomRecord? = nil, status: LoomRecord? = nil, tokens: Value? = nil, force: Bool = false) {
        var changed = false
        snapshot.modify { current in
            var next = current
            if let meta { next.meta = meta }
            if let status { next.status = status }
            if let tokens { next.tokens = tokens }
            let metrics = (try? Self(meta: next.meta, status: next.status, tokens: next.tokens))
                ?? (try? Self(meta: next.meta, status: next.status, tokens: .record(LoomRecord())))
            guard let metrics else { return current }
            next.metrics = metrics
            changed = force || metrics != current.metrics
            return next
        }
        if changed { revisions.putNext(()) }
    }

    private static let skinObservation: NSObjectProtocol = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: .main) { _ in
        update(tokens: LoomSkinHost.chatTokens)
    }

    #if DEBUG
    private static let observation: LoomScreenSource.DevelopmentObservation = {
        if let document = try? source.developmentDocument() { update(meta: document.meta) }
        return source.observeDevelopment { update(meta: $0.meta) }
    }()

    private static let statusObservation: LoomScreenSource.DevelopmentObservation = {
        let apply = { (document: Document) in
            ChatHistoryStatus.reload(document)
            update(status: ChatHistoryStatus.builtInMetrics(document), force: true)
        }
        if let document = try? ChatHistoryStatus.source.developmentDocument() { apply(document) }
        return ChatHistoryStatus.source.observeDevelopment(apply)
    }()
    #endif

    public static var current: Self {
        _ = skinObservation
        return snapshot.with { $0.metrics }
    }

    public static var changes: Signal<Void, NoError> {
        _ = skinObservation
        #if DEBUG
        _ = observation
        _ = statusObservation
        #endif
        return revisions.signal()
    }

    public var bubbleRuns: BubbleRunRule {
        BubbleRunRule(window: Int32(groupWindow), joinsRoundVideos: groupRoundVideos > 0)
    }

    public func isWide(rowWidth: CGFloat) -> Bool {
        historyWideWidth > 0 && rowWidth >= historyWideWidth
    }

    public var wideAvatarsInGroups: Bool { wideAvatars >= 1 }

    public var wideAvatarsInPrivateChats: Bool { historyWideWidth > 0 && wideAvatars >= 2 }

    public static let bubbleRowMargins: CGFloat = 4

    public func bubbleGapDelta(attachedBelow: Bool) -> CGFloat {
        (attachedBelow ? bubbleGap : bubbleGroupGap) - Self.bubbleRowMargins
    }

    public var avatarShift: CGFloat { avatarLeft - historyInset }

    public var fileTextInset: CGFloat { fileButton + fileButtonGap }
}

public struct ChatBubbleFonts: Equatable {
    public let name: CGFloat
    public let nameWeight: CGFloat
    public let forward: CGFloat
    public let comments: CGFloat
    public let commentsCount: CGFloat
    public let meta: CGFloat
    public let rank: CGFloat

    private struct InvalidSize: Error, CustomStringConvertible { let name: String; var description: String { name } }

    private static let bundled: ChatBubbleFonts = {
        do {
            let document = try LoomScreenSource.bundled(id: "chat.history.fonts", bundle: ChatCoreBundle.bundle).bundledDocument()
            func size(_ name: String) throws -> CGFloat {
                guard let value = document.meta[name]?.asDouble, value.isFinite, value > 0 else { throw InvalidSize(name: name) }
                return CGFloat(value)
            }
            return ChatBubbleFonts(name: try size("nameFontSize"), nameWeight: try size("nameFontWeight"), forward: try size("forwardFontSize"),
                                   comments: try size("commentsFontSize"), commentsCount: try size("commentsCountFontSize"), meta: try size("metaFontSize"),
                                   rank: try size("rankFontSize"))
        } catch {
            preconditionFailure("Invalid bundled chat.history.fonts: \(error)")
        }
    }()

    public static var current: ChatBubbleFonts { bundled.styled(MessageBubbleStyle.current, nameWeight: ChatHistoryMetrics.current.nameFontWeight) }

    public init(name: CGFloat, nameWeight: CGFloat, forward: CGFloat, comments: CGFloat, commentsCount: CGFloat, meta: CGFloat, rank: CGFloat) {
        self.name = name
        self.nameWeight = nameWeight
        self.forward = forward
        self.comments = comments
        self.commentsCount = commentsCount
        self.meta = meta
        self.rank = rank
    }

    public func styled(_ style: MessageBubbleStyle, nameWeight: CGFloat? = nil) -> ChatBubbleFonts {
        ChatBubbleFonts(name: style.fontSize ?? name, nameWeight: nameWeight ?? self.nameWeight, forward: style.fontSize ?? forward,
                        comments: style.fontSize ?? comments, commentsCount: style.fontSize ?? commentsCount, meta: style.metaFontSize ?? meta,
                        rank: style.metaFontSize ?? rank)
    }
}

extension ChatHistoryMetrics {
    public static let inlineAvatarSize: CGFloat = 18

    public static var defaultContentInnerInset: CGFloat {
        return 7
    }

    public static func bubbleNeighbors(mergedAbove: Bool, mergedBelow: Bool, side: Bool) -> MessageBubbleImageNeighbors {
        if mergedBelow && mergedAbove {
            return .both
        } else if mergedBelow {
            return .top(side: side)
        } else if mergedAbove {
            return side ? .side : .bottom
        } else {
            return side ? .side : MessageBubbleImageNeighbors.none
        }
    }

    public static var channelCommentsBubbleHeight: CGFloat {
        return current.commentsHeight
    }

}
