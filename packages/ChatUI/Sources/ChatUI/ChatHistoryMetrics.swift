import AppKit
import InputDataUI
import LoomCore
import SwiftSignalKit
import TelegramTheme

struct ChatHistoryMetrics: Equatable {
    let adminBadgeInset: CGFloat
    let adminBadgeTrailingInset: CGFloat
    let plainAdminBadgeGap: CGFloat
    let plainAdminBadgeStatusOverlap: CGFloat
    let centeredThreadTailInset: CGFloat
    let timestampBottomInset: CGFloat
    let timestampBareOverlayInset: CGFloat
    let timestampVideoBottomInset: CGFloat
    let timestampOverlayTrailingOffset: CGFloat
    let timestampOverlayBottomOffset: CGFloat
    let timestampOverlayMinimumX: CGFloat
    let timestampTranscriptionGap: CGFloat
    let timestampIncomingVideoTrailingInset: CGFloat
    let serviceVerticalTopicOffset: CGFloat
    let datePillMaximumWidthInset: CGFloat
    let datePillVerticalTopicWidthInset: CGFloat
    let servicePillHorizontalInset: CGFloat
    let servicePillVerticalInset: CGFloat
    let dateCounterGap: CGFloat
    let dateRowHeight: CGFloat
    let topicTitleWidthInset: CGFloat
    let forumTopicPillHeight: CGFloat
    let peerTopicPillHeight: CGFloat
    let forumTopicVerticalPadding: CGFloat
    let peerTopicVerticalPadding: CGFloat
    let topicIconSize: CGFloat
    let topicIconOffset: CGFloat
    let topicTitleGap: CGFloat
    let topicChevronGap: CGFloat
    let topicChevronRise: CGFloat
    let topicLineHeight: CGFloat
    let unreadRowHeight: CGFloat
    let unreadHorizontalInset: CGFloat
    let unreadVerticalInset: CGFloat
    let unreadRadius: CGFloat
    let emptyPeerTextMaximumWidth: CGFloat
    let emptyPeerTextWidthInset: CGFloat
    let emptyPeerCardPadding: CGFloat
    let emptyPeerCardRadius: CGFloat
    let emptyPeerObstructionGap: CGFloat
    let bubbleEmptySpacerHeight: CGFloat
    let plainEmptySpacerHeight: CGFloat
    let commentsTextWidthInset: CGFloat
    let commentsRowHeight: CGFloat
    let repliesTopInset: CGFloat
    let repliesBottomInset: CGFloat
    let repliesHorizontalInset: CGFloat
    let repliesMaximumWidth: CGFloat
    let repliesContentHorizontalInset: CGFloat
    let repliesContentVerticalInset: CGFloat
    let repliesCornerRadius: CGFloat
    let newThreadCardWidth: CGFloat
    let newThreadContentInset: CGFloat
    let newThreadVerticalSpace: CGFloat
    let newThreadCardHeightInset: CGFloat
    let newThreadPhotoTopInset: CGFloat
    let newThreadItemGap: CGFloat
    let newThreadRadius: CGFloat
    let userInfoCardWidth: CGFloat
    let userInfoCardHeightInset: CGFloat
    let userInfoRowFooterSpace: CGFloat
    let userInfoSectionInset: CGFloat
    let userInfoAttributeSpacing: CGFloat
    let userInfoRadius: CGFloat

    private static let source = LoomScreenSource.bundled(id: "chat.history.metrics", bundle: .module)

    private struct InvalidMetric: Error {
        let name: String
    }

    private init(document: Document) throws {
        func measure(_ name: String) throws -> CGFloat {
            guard let value = document.meta[name]?.asDouble, value.isFinite, value >= 0 else {
                throw InvalidMetric(name: name)
            }
            return CGFloat(value)
        }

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
        serviceVerticalTopicOffset = try measure("serviceVerticalTopicOffset")
        datePillMaximumWidthInset = try measure("datePillMaximumWidthInset")
        datePillVerticalTopicWidthInset = try measure("datePillVerticalTopicWidthInset")
        servicePillHorizontalInset = try measure("servicePillHorizontalInset")
        servicePillVerticalInset = try measure("servicePillVerticalInset")
        dateCounterGap = try measure("dateCounterGap")
        dateRowHeight = try measure("dateRowHeight")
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
        unreadRadius = try measure("unreadRadius")
        emptyPeerTextMaximumWidth = try measure("emptyPeerTextMaximumWidth")
        emptyPeerTextWidthInset = try measure("emptyPeerTextWidthInset")
        emptyPeerCardPadding = try measure("emptyPeerCardPadding")
        emptyPeerCardRadius = try measure("emptyPeerCardRadius")
        emptyPeerObstructionGap = try measure("emptyPeerObstructionGap")
        bubbleEmptySpacerHeight = try measure("bubbleEmptySpacerHeight")
        plainEmptySpacerHeight = try measure("plainEmptySpacerHeight")
        commentsTextWidthInset = try measure("commentsTextWidthInset")
        commentsRowHeight = try measure("commentsRowHeight")
        repliesTopInset = try measure("repliesTopInset")
        repliesBottomInset = try measure("repliesBottomInset")
        repliesHorizontalInset = try measure("repliesHorizontalInset")
        repliesMaximumWidth = try measure("repliesMaximumWidth")
        repliesContentHorizontalInset = try measure("repliesContentHorizontalInset")
        repliesContentVerticalInset = try measure("repliesContentVerticalInset")
        repliesCornerRadius = try measure("repliesCornerRadius")
        newThreadCardWidth = try measure("newThreadCardWidth")
        newThreadContentInset = try measure("newThreadContentInset")
        newThreadVerticalSpace = try measure("newThreadVerticalSpace")
        newThreadCardHeightInset = try measure("newThreadCardHeightInset")
        newThreadPhotoTopInset = try measure("newThreadPhotoTopInset")
        newThreadItemGap = try measure("newThreadItemGap")
        newThreadRadius = try measure("newThreadRadius")
        userInfoCardWidth = try measure("userInfoCardWidth")
        userInfoCardHeightInset = try measure("userInfoCardHeightInset")
        userInfoRowFooterSpace = try measure("userInfoRowFooterSpace")
        userInfoSectionInset = try measure("userInfoSectionInset")
        userInfoAttributeSpacing = try measure("userInfoAttributeSpacing")
        userInfoRadius = try measure("userInfoRadius")
        guard unreadRowHeight > unreadVerticalInset * 2 else { throw InvalidMetric(name: "unreadRowHeight") }
    }

    private static func bundled() -> Self {
        do {
            return try Self(document: source.bundledDocument())
        } catch {
            preconditionFailure("Invalid bundled chat.history.metrics: \(error)")
        }
    }

    #if DEBUG
    private static let snapshot = Atomic(value: bundled())
    private static let revisions = ValuePipe<Void>()

    private static func apply(_ document: Document) {
        guard let metrics = try? Self(document: document) else { return }
        let previous = snapshot.swap(metrics)
        if previous != metrics { revisions.putNext(()) }
    }

    private static let observation: LoomScreenSource.DevelopmentObservation = {
        if let document = try? source.developmentDocument() { apply(document) }
        return source.observeDevelopment(apply)
    }()

    static var current: Self { snapshot.with { $0 } }

    static var changes: Signal<Void, NoError> {
        _ = observation
        return revisions.signal()
    }
    #else
    static let current = bundled()
    #endif
}

extension ChatHistoryMetrics {
    public static let inlineAvatarSize: CGFloat = 18

    public static var defaultContentInnerInset: CGFloat {
        return 7
    }

    static func bubbleNeighbors(mergedAbove: Bool, mergedBelow: Bool, side: Bool) -> MessageBubbleImageNeighbors {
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
        return 42
    }

    public static var channelCommentsHeight: CGFloat {
        return 16
    }
}
