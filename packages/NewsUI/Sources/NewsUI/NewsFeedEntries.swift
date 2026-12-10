import Cocoa
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import Localization
import TGUIKit
import SwiftSignalKit

enum NewsEntry: Comparable, Identifiable {
    case post(index: Int, post: NewsPost, isActive: Bool, hidesSeparator: Bool, feedback: NewsPostRowFeedback?)
    case feedback(index: Int, post: NewsPost, phase: NewsPostFeedbackPhase, fading: Bool, appearTime: Double?)
    case interests(index: Int, categories: [EngineInterestCategory], selected: Set<Int32>, touched: Bool)
    case loading(index: Int, fills: Bool)
    case empty(index: Int, text: String, action: NewsEmptyAction?)

    static let loadingStableId: AnyHashable = "loading"

    var index: Int {
        switch self {
        case let .post(index, _, _, _, _):
            return index
        case let .feedback(index, _, _, _, _):
            return index
        case let .interests(index, _, _, _):
            return index
        case let .loading(index, _):
            return index
        case let .empty(index, _, _):
            return index
        }
    }

    var stableId: AnyHashable {
        switch self {
        case let .post(_, post, _, _, _):
            return post.identity
        case let .feedback(_, post, _, _, _):
            return NewsPostFeedbackPanelId(post: post.identity)
        case .interests:
            return "interests"
        case .loading:
            return NewsEntry.loadingStableId
        case .empty:
            return "empty"
        }
    }

    static func ==(lhs: NewsEntry, rhs: NewsEntry) -> Bool {
        switch lhs {
        case let .post(_, post, isActive, hidesSeparator, feedback):
            if case .post(_, post, isActive, hidesSeparator, feedback) = rhs {
                return true
            }
            return false
        case let .feedback(_, post, phase, fading, appearTime):
            if case .feedback(_, post, phase, fading, appearTime) = rhs {
                return true
            }
            return false
        case let .interests(_, categories, selected, touched):
            if case .interests(_, categories, selected, touched) = rhs {
                return true
            }
            return false
        case let .loading(_, fills):
            if case .loading(_, fills) = rhs {
                return true
            }
            return false
        case let .empty(_, text, action):
            if case .empty(_, text, action) = rhs {
                return true
            }
            return false
        }
    }

    static func <(lhs: NewsEntry, rhs: NewsEntry) -> Bool {
        return lhs.index < rhs.index
    }

    func row(_ arguments: NewsArguments, initialSize: NSSize) -> NewsRow {
        switch self {
        case let .post(_, post, isActive, hidesSeparator, feedback):
            return NewsPostRowItem(initialSize, stableId: stableId, context: arguments.context, post: post, isActive: isActive, hidesSeparator: hidesSeparator, feedback: feedback, arguments: arguments)
        case let .feedback(_, post, phase, fading, appearTime):
            let restoring = post.isReaderPresentation ? NewsPostRowItem(initialSize, stableId: post.identity, context: arguments.context, post: post, isActive: false, hidesSeparator: false, feedback: NewsPostRowFeedback(swipes: true, fading: false, appearTime: nil), arguments: arguments) : nil
            return NewsPostFeedbackRowItem(initialSize, stableId: stableId, context: arguments.context, post: post, phase: phase, fading: fading, appearTime: appearTime, restoring: restoring, undo: {
                arguments.undoFeedback(post)
            }, undoMorph: {
                arguments.undoFeedbackMorph(post)
            }, choose: { choice in
                arguments.chooseFeedback(post, choice)
            })
        case let .interests(_, categories, selected, touched):
            return NewsInterestsRowItem(initialSize, stableId: stableId, context: arguments.context, categories: categories, selected: selected, acknowledged: touched && !selected.isEmpty, toggle: arguments.toggleInterest)
        case let .loading(_, fills):
            return NewsShimmerRowItem(initialSize, stableId: stableId, fills: fills)
        case let .empty(_, text, action):
            return NewsEmptyRowItem(initialSize, stableId: stableId, text: text, actionTitle: action?.title, action: action.map { action in
                return {
                    arguments.performEmptyAction(action)
                }
            })
        }
    }
}

enum NewsListStatus {
    case none
    case loading
    case empty(String, NewsEmptyAction?)
}

func newsEntries(_ state: NewsState, tab: NewsTab, reader: Bool = false) -> [NewsEntry] {
    let errorText = L.news.controllerLoadFailed
    let items: [NewsFeedItem]
    let status: NewsListStatus

    switch tab {
    case .recommended:
        guard let feed = state.forYou, feed.state.didLoadSnapshot else { return [] }
        guard state.reloading != .recommended else {
            return [.loading(index: 0, fills: true)]
        }
        items = feed.items
        if !feed.hasPosts {
            if feed.state.hasError {
                status = .empty(errorText, .retryForYou)
            } else if feed.state.isExhausted && !feed.state.isLoadingMore {
                status = .empty(L.news.controllerNoPosts, .refreshForYou)
            } else {
                return [.loading(index: 0, fills: true)]
            }
        } else if feed.state.isLoadingMore {
            status = .loading
        } else if feed.state.hasError {
            status = .empty(errorText, .retryForYou)
        } else {
            status = .none
        }
    case .added:
        guard let feed = state.added, feed.state.didLoadSnapshot else { return [] }
        guard state.reloading != .added, !state.addedJumping else {
            return [.loading(index: 0, fills: true)]
        }
        if !feed.isResolved && feed.posts.isEmpty { return [] }
        items = feed.posts.map { .post($0) }
        if feed.posts.isEmpty {
            if feed.state.isLoadingInitial {
                return [.loading(index: 0, fills: true)]
            } else if feed.state.hasError {
                status = .empty(errorText, .retryAdded)
            } else {
                status = .empty(L.news.controllerChannelsEmpty, nil)
            }
        } else {
            status = .none
        }
    }

    var entries: [NewsEntry] = []
    var index: Int = 0
    for (i, item) in items.enumerated() {
        switch item {
        case .interests:
            guard let interests = state.interests, !interests.categories.isEmpty else {
                continue
            }
            entries.append(.interests(index: index, categories: interests.categories, selected: state.selectedInterestIds, touched: state.interestsTouched))
            index += 1
        case var .post(post):
            post.presentationScope = tab == .recommended ? 0 : 1
            post.translateTo = tab == .recommended ? state.forYouTranslateTo : nil
            let selectedMode = state.rowModes[post.presentationScope]?[post.identity] ?? state.displayMode
            post.locksDisplayMode = reader || state.hasReader
            if reader {
                post.displayMode = state.readerMode
            } else if state.hasReader {
                post.displayMode = .compact
            } else if let stage = state.modeStage, stage.readyPostIds[post.presentationScope]?.contains(post.identity) != true {
                post.displayMode = stage.displayedModes[post.presentationScope]?[post.identity] ?? stage.previousOverrides[post.presentationScope]?[post.identity] ?? stage.previousMode
            } else {
                post.displayMode = selectedMode
            }
            post.isTextExpanded = state.expandedText.contains(post.identity)
            post.animatesPresentation = !post.locksDisplayMode && !state.searchVisible && state.tab == tab && state.modeStage?.phase != .remaining
            let isActive = post.messageId == state.selectedPostId
            var nextIsActive = false
            if i + 1 < items.count, case let .post(next) = items[i + 1] {
                nextIsActive = next.messageId == state.selectedPostId
            }
            var rowFeedback: NewsPostRowFeedback?
            if tab == .recommended {
                switch state.feedback.row(post: post.identity, channel: post.peer.id) {
                case .hidden:
                    continue
                case let .panel(phase, fading):
                    entries.append(.feedback(index: index, post: post, phase: phase, fading: fading, appearTime: state.panelAppearTimes[post.identity]))
                    index += 1
                    continue
                case let .post(fading):
                    let appearTime = reader && state.morphRestored.contains(post.identity) ? nil : state.postAppearTimes[post.identity]
                    rowFeedback = NewsPostRowFeedback(swipes: !state.feedback.isLeaving(post.identity), fading: fading, appearTime: appearTime, liked: state.feedback.likedPosts.contains(post.identity))
                }
            }
            entries.append(.post(index: index, post: post, isActive: isActive, hidesSeparator: isActive || nextIsActive, feedback: rowFeedback))
            index += 1
        }
    }

    switch status {
    case .none:
        break
    case .loading:
        entries.append(.loading(index: index, fills: false))
    case let .empty(text, action):
        entries.append(.empty(index: index, text: text, action: action))
    }

    return entries
}

let newsAppearStagger: Double = 0.045
let newsAppearMaxStaggerIndex: Int = 8
let newsLensDelay: Double = 0.14
let newsLensStagger: Double = 0.06

func newsLensIn(_ tableView: NewsFeedList, stableIds: [AnyHashable]) {
    tableView.playLens(stableIds: stableIds, delay: newsLensDelay, stagger: newsLensStagger)
}

func newsLandingMark(_ tableView: NewsFeedList, stableId: AnyHashable) {
    tableView.playLens(stableIds: [stableId], delay: 0, stagger: 0, landing: true)
}

func newsCascadeIn(_ tableView: NewsFeedList) {
    tableView.playCascade(stagger: newsAppearStagger, maxIndex: newsAppearMaxStaggerIndex)
}

enum NewsScroll {
    case initial
    case keep
    case top
    case bottom(AnyHashable)
}

func newsAddedScroll(_ state: NewsState) -> NewsScroll {
    guard let feed = state.added, feed.state.windowAnchor == .readMark, let post = newsAddedFirstUnreadPost(feed.posts, readMark: state.addedReadMark) else {
        return .top
    }
    return .bottom(post.identity)
}

func newsBaseIdentity(_ stableId: AnyHashable) -> AnyHashable {
    if let panelId = stableId.base as? NewsPostFeedbackPanelId {
        return AnyHashable(panelId.post)
    }
    return stableId
}

func newsFeedScroll(_ scroll: NewsScroll, leftIds: [AnyHashable], rightIds: [AnyHashable], preservesPrepends: Bool) -> NewsFeedScroll {
    switch scroll {
    case .initial:
        return .keep
    case .top:
        return .top
    case let .bottom(stableId):
        return .bottom(stableId)
    case .keep:
        let common = Set(leftIds).intersection(rightIds)
        let keepsOrder = leftIds.filter { common.contains($0) } == rightIds.filter { common.contains($0) }
        let prepended = (rightIds.firstIndex(where: { common.contains($0) }) ?? 0) > 0
        return (!keepsOrder || prepended) && preservesPrepends ? .saveVisible : .keep
    }
}

private let newsFarRowScreens: CGFloat = 6

private func newsScrollStartsAtTop(_ scroll: NewsScroll) -> Bool {
    switch scroll {
    case .initial, .top:
        return true
    case .keep, .bottom:
        return false
    }
}

func prepareTransition(left: [AppearanceWrapperEntry<NewsEntry>], right: [AppearanceWrapperEntry<NewsEntry>], initialSize: NSSize, arguments: NewsArguments, scroll: NewsScroll, preservesPrepends: Bool, releasesFar: Bool = true) -> NewsFeedUpdate {
    let diff = newsStableDiff(left: left, right: right, id: { $0.stableId })
    let makeRow: (AppearanceWrapperEntry<NewsEntry>) -> NewsRow = { entry in
        let row = entry.entry.row(arguments, initialSize: initialSize)
        _ = row.makeSize(initialSize.width)
        return row
    }
    let removed = diff.deleted
    let releasesFarRows = releasesFar && left.isEmpty && initialSize.height > 0 && newsScrollStartsAtTop(scroll)
    var rowTop: CGFloat = 0
    let inserted = diff.inserted.map { entry -> (Int, NewsRow) in
        let row = makeRow(entry.1)
        if releasesFarRows, rowTop > initialSize.height * newsFarRowScreens, let post = row as? NewsPostRowItem {
            post.releasePayload()
        }
        rowTop += row.height
        return (entry.0, row)
    }
    let updated = diff.updated.map { ($0.0, makeRow($0.1)) }
    var leftIds: [AnyHashable] = []
    var rightIds: [AnyHashable] = []
    if case .keep = scroll {
        leftIds = left.map { newsBaseIdentity($0.stableId) }
        rightIds = right.map { newsBaseIdentity($0.stableId) }
    }
    let feedScroll = newsFeedScroll(scroll, leftIds: leftIds, rightIds: rightIds, preservesPrepends: preservesPrepends)
    return NewsFeedUpdate(deleted: removed, inserted: inserted, updated: updated, scroll: feedScroll)
}
