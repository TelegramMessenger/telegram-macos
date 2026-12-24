import Foundation
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import Localization
import InputDataUI
import LoomCore
import NewsRules
import SwiftSignalKit

struct NewsEntry: Comparable {
    enum Content: Equatable {
        case post(post: NewsPost, isActive: Bool, hidesSeparator: Bool, feedback: NewsPostRowFeedback?)
        case feedback(post: NewsPost, phase: NewsPostFeedbackPhase, fading: Bool, appearTime: Double?)
        case interests(categories: [EngineInterestCategory], selected: Set<Int32>, touched: Bool)
        case loading(fills: Bool)
        case empty(LoomRecord)
    }

    static let loadingStableId: AnyHashable = "loading"
    static let skeleton = [NewsEntry(index: 0, content: .loading(fills: true))]

    let index: Int
    let content: Content

    var stableId: AnyHashable {
        switch content {
        case let .post(post, _, _, _):
            return post.identity
        case let .feedback(post, _, _, _):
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
        lhs.content == rhs.content
    }

    static func <(lhs: NewsEntry, rhs: NewsEntry) -> Bool {
        return lhs.index < rhs.index
    }

    func row(_ arguments: NewsArguments, initialSize: NSSize) -> NewsRow {
        switch content {
        case let .post(post, isActive, hidesSeparator, feedback):
            return NewsPostRowItem(initialSize, stableId: stableId, context: arguments.context, post: post, isActive: isActive, hidesSeparator: hidesSeparator, feedback: feedback, arguments: arguments)
        case let .feedback(post, phase, fading, appearTime):
            let restoring = post.isReaderPresentation ? NewsPostRowItem(initialSize, stableId: post.identity, context: arguments.context, post: post, isActive: false, hidesSeparator: false, feedback: NewsPostRowFeedback(swipes: true, fading: false, appearTime: nil), arguments: arguments) : nil
            return NewsPostFeedbackRowItem(initialSize, stableId: stableId, post: post, phase: phase, fading: fading, appearTime: appearTime, restoring: restoring, undo: {
                arguments.undoFeedback(post)
            }, undoMorph: {
                arguments.undoFeedbackMorph(post)
            }, choose: { choice in
                arguments.chooseFeedback(post, choice)
            })
        case let .interests(categories, selected, touched):
            return NewsInterestsRowItem(initialSize, stableId: stableId, categories: categories, selected: selected, acknowledged: touched && !selected.isEmpty, toggle: arguments.toggleInterest)
        case let .loading(fills):
            return NewsShimmerRowItem(initialSize, stableId: stableId, fills: fills)
        case let .empty(message):
            let action = message["action"]?.asString.flatMap(NewsEmptyAction.init(rawValue:))
            return NewsEmptyRowItem(initialSize, stableId: stableId, message: message, action: action.map { value in
                { arguments.performEmptyAction(value) }
            })
        }
    }
}

private enum NewsFeedPresentation {
    private final class Strings: LoomEnvironment {
        func localized(_ key: String) -> String { translate(key: key, []) }
    }

    private static let strings = Strings()
    private static let fields = LoomShapeBuilder([
        "shown", "added", "loaded", "reloading", "jumping", "resolved", "hasPosts", "loadingInitial", "loadingMore", "failed", "exhausted", "sidebar", "interestsRow", "hasCategories"
    ])

    private static let expression = LoomScreenSource.bundledPlan(id: "news.feed.plan", bundle: .module, input: "feed")

    static func plan(_ state: NewsState, tab: NewsTab, sidebar: Bool) -> LoomRecord {
        let reloading = state.reloading == tab
        let input: Value
        switch tab {
        case .recommended:
            let feed = state.forYou
            input = fields.make(.bool(state.shown), .bool(false), .bool(feed?.state.didLoadSnapshot == true), .bool(reloading), .bool(false), .bool(true),
                                .bool(feed?.hasPosts == true), .bool(false), .bool(feed?.state.isLoadingMore == true),
                                .bool(feed?.state.hasError == true), .bool(feed?.state.isExhausted == true), .bool(sidebar),
                                .bool(feed?.items.first == .interests), .bool(state.interests?.categories.isEmpty == false))
        case .added:
            let feed = state.added
            input = fields.make(.bool(state.shown), .bool(true), .bool(feed?.state.didLoadSnapshot == true), .bool(reloading), .bool(state.addedJumping),
                                .bool(feed?.isResolved == true), .bool(feed?.posts.isEmpty == false),
                                .bool(feed?.state.isLoadingInitial == true), .bool(false), .bool(feed?.state.hasError == true), .bool(false),
                                .bool(sidebar), .bool(false), .bool(false))
        }
        guard case let .record(result) = expression.evaluate(input, environment: strings) else {
            preconditionFailure("Invalid News feed plan")
        }
        return result
    }
}

enum NewsFeedRowsPresentation {
    private static let document = try? LoomScreenSource.bundled(id: "news.feed.rows", bundle: .module).bundledDocument()

    private static func resolve(_ event: String, _ arguments: [Value]) -> [Value] {
        guard let document else {
            assertionFailure("Missing News row projection")
            return []
        }
        let runtime = LoomRuntime(document: document, trust: .app)
        runtime.handle(event, arguments)
        return runtime.value(of: "rows")?.asList ?? []
    }

    static func search(_ posts: [NewsPost], presentation: NewsSearchPresentation, query: String, previousQuery: String?) -> LoomRecord {
        guard let document else {
            assertionFailure("Missing News row projection")
            return [:]
        }
        let runtime = LoomRuntime(document: document, trust: .app)
        runtime.handle("search", [
            .list(posts.map { .string($0.identity) }),
            .record([
                "scope": .int(presentation.scope), "mode": .int(presentation.mode.rawValue),
                "overrides": .record(presentation.rowModes.mapValues { .int($0.rawValue) }),
                "expanded": .record(LoomRecord(pairs: presentation.expandedText.map { ($0, .bool(true)) })),
                "locked": .bool(presentation.locksDisplayMode),
            ]),
            .string(query), previousQuery.map(Value.string) ?? .null,
        ])
        guard case let .record(plan) = runtime.value(of: "searchPlan") else { return [:] }
        return plan
    }

    static func related(_ records: [Value], post: String, channel: PeerId) -> [String] {
        resolve("related", [.list(records), .string(post), .int(Int(channel.toInt64()))]).compactMap(\.asString)
    }

    static func plan(_ items: [NewsFeedItem], state: NewsState, tab: NewsTab, reader: Bool) -> [Value] {
        let stage = state.modeStage
        let recommended = tab == .recommended
        let scope = tab.index
        let selectedOverrides = state.rowModes[scope]
        let displayedModes = stage?.displayedModes[scope]
        let previousOverrides = stage?.previousOverrides[scope]
        let ready = stage?.readyPostIds[scope]
        let records: [Value] = items.map { item in
            guard let post = item.post else { return .record(["interests": true]) }
            let identity = post.identity
            var record = recommended ? state.feedback.presentationFacts(
                post: identity, channel: post.peer.id, panelTime: state.panelAppearTimes[identity],
                appearTime: state.postAppearTimes[identity], morphRestored: state.morphRestored.contains(identity)
            ) : [:]
            record["active"] = .bool(post.messageId == state.selectedPostId)
            record["textExpanded"] = .bool(state.expandedText.contains(identity))
            record["overrideMode"] = selectedOverrides?[identity].map { .int($0.rawValue) } ?? .null
            record["displayedMode"] = displayedModes?[identity].map { .int($0.rawValue) } ?? .null
            record["previousOverride"] = previousOverrides?[identity].map { .int($0.rawValue) } ?? .null
            record["transitionReady"] = .bool(ready?.contains(identity) == true)
            return .record(record)
        }
        return resolve("project", [.list(records), .record([
            "recommended": .bool(recommended), "reader": .bool(reader), "hasReader": .bool(state.hasReader),
            "hasInterests": .bool(state.interests?.categories.isEmpty == false),
            "searchVisible": .bool(state.searchVisible), "selectedTab": .bool(state.tab == tab),
            "transitionRemaining": .bool(stage?.phase == .remaining),
            "previousMode": stage.map { .int($0.previousMode.rawValue) } ?? .null,
            "readerMode": .int(state.readerMode.rawValue), "displayMode": .int(state.displayMode.rawValue)
        ])])
    }
}

func newsEntries(_ state: NewsState, tab: NewsTab, reader: Bool = false, sidebar: Bool = false) -> [NewsEntry] {
    let plan = NewsFeedPresentation.plan(state, tab: tab, sidebar: sidebar)
    if plan["kind"]?.asString == "hidden" { return [] }
    if plan["kind"]?.asString == "skeleton" { return NewsEntry.skeleton }

    let items = tab == .recommended ? state.forYou?.items ?? [] : state.added?.posts.map(NewsFeedItem.post) ?? []
    let footer: NewsEntry.Content?
    switch plan["kind"]?.asString {
    case "more":
        footer = .loading(fills: false)
    case "message":
        footer = .empty(plan)
    default:
        footer = nil
    }

    var entries: [NewsEntry] = []
    for value in NewsFeedRowsPresentation.plan(items, state: state, tab: tab, reader: reader) {
        guard case let .record(row) = value, let index = row["index"]?.asInt, items.indices.contains(index) else { continue }
        let content: NewsEntry.Content
        switch items[index] {
        case .interests:
            guard let interests = state.interests else { continue }
            content = .interests(categories: interests.categories, selected: state.selectedInterestIds, touched: state.interestsTouched)
        case var .post(post):
            if tab == .recommended, state.hiddenForYouChannels.contains(post.peer.id) { continue }
            post.presentationScope = tab.index
            post.translateTo = tab == .recommended ? state.forYouTranslateTo : nil
            post.translating = post.translateTo != nil && state.translating.contains(post.message.id)
            post.displayMode = row["mode"]?.asInt.flatMap(NewsDisplayMode.init(rawValue:)) ?? post.displayMode
            post.locksDisplayMode = row["locksMode"]?.isTruthy == true
            post.isTextExpanded = row["expanded"]?.isTruthy == true
            post.animatesPresentation = row["animates"]?.isTruthy == true
            let fading = row["fading"]?.isTruthy == true
            if row["kind"]?.asString == "panel" {
                let phase = row["panel"]?.asString.flatMap(NewsPostFeedbackChoice.init(rawValue:)).map(NewsPostFeedbackPhase.done) ?? .asking
                content = .feedback(post: post, phase: phase, fading: fading, appearTime: row["panelTime"]?.asFiniteDouble)
            } else {
                let feedback = row["feedback"]?.isTruthy == true ? NewsPostRowFeedback(
                    swipes: row["swipes"]?.isTruthy == true, fading: fading,
                    appearTime: row["appearTime"]?.asFiniteDouble, liked: row["liked"]?.isTruthy == true
                ) : nil
                content = .post(post: post, isActive: row["active"]?.isTruthy == true,
                                hidesSeparator: row["hidesSeparator"]?.isTruthy == true, feedback: feedback)
            }
        }
        entries.append(NewsEntry(index: entries.count, content: content))
    }

    if let footer {
        entries.append(NewsEntry(index: entries.count, content: footer))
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
    let diff = newsStableDiff(left: left, right: right, id: { $0.entry.stableId })
    let makeRow: (AppearanceWrapperEntry<NewsEntry>) -> NewsRow = { entry in
        let row = entry.entry.row(arguments, initialSize: initialSize)
        _ = row.makeSize(initialSize.width)
        return row
    }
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
        leftIds = left.map { newsBaseIdentity($0.entry.stableId) }
        rightIds = right.map { newsBaseIdentity($0.entry.stableId) }
    }
    let feedScroll = newsFeedScroll(scroll, leftIds: leftIds, rightIds: rightIds, preservesPrepends: preservesPrepends)
    return NewsFeedUpdate(deleted: diff.deleted, inserted: inserted, updated: updated, scroll: feedScroll)
}
