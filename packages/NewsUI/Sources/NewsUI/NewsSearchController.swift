import Cocoa
import FoundationUtils
import TGUIKit
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils

enum NewsSearchResults: Equatable {
    case posts(query: String, posts: [NewsPost])
    case failed(query: String)

    var query: String {
        switch self {
        case let .posts(query, _), let .failed(query):
            return query
        }
    }
}

private struct NewsSearchItemArguments {
    let news: NewsArguments
}

private enum NewsSearchEntry: Comparable, Identifiable {
    case post(index: Int, post: NewsPost)

    var index: Int {
        switch self {
        case let .post(index, _):
            return index
        }
    }

    var stableId: AnyHashable {
        switch self {
        case let .post(_, post):
            return post.identity
        }
    }

    static func ==(lhs: NewsSearchEntry, rhs: NewsSearchEntry) -> Bool {
        switch lhs {
        case let .post(_, post):
            if case .post(_, post) = rhs {
                return true
            }
            return false
        }
    }

    static func <(lhs: NewsSearchEntry, rhs: NewsSearchEntry) -> Bool {
        return lhs.index < rhs.index
    }

    func row(_ arguments: NewsSearchItemArguments, initialSize: NSSize) -> NewsRow {
        switch self {
        case let .post(_, post):
            return NewsPostRowItem(initialSize, stableId: stableId, context: arguments.news.context, post: post, isActive: false, hidesSeparator: false, feedback: nil, arguments: arguments.news)
        }
    }
}

private func newsSearchEntries(_ results: NewsSearchResults?) -> [NewsSearchEntry] {
    guard case let .posts(_, posts)? = results else {
        return []
    }
    return posts.enumerated().map { .post(index: $0.offset, post: $0.element) }
}

func newsSearchResults(service: any NewsFeedService, query: String, limit: Int32, delay interval: Double) -> Signal<NewsSearchResults, NoError> {
    return (Signal<[EngineFeedEntry]?, NoError>.complete()
    |> delay(interval, queue: .mainQueue())
    |> then(service.search(query: query, limit: limit)))
    |> mapToSignal { entries -> Signal<NewsSearchResults, NoError> in
        guard let entries else {
            return .single(.failed(query: query))
        }
        if entries.isEmpty {
            return .single(.posts(query: query, posts: []))
        }
        return newsSearchPosts(service: service, entries: entries)
        |> map { .posts(query: query, posts: $0) }
    }
}

struct NewsSearchPresentation: Equatable {
    var mode: NewsDisplayMode = .saved
    var rowModes: [String: NewsDisplayMode] = [:]
    var expandedText = Set<String>()
    var scope = 2
    var locksDisplayMode = false
}

struct NewsSearchItems {
    let items: [NewsRow]
    let scrollsToTop: Bool
}

func newsSearchItems(results: Signal<NewsSearchResults?, NoError>, presentation: Signal<NewsSearchPresentation, NoError>, initialSize: Atomic<NSSize>, arguments: NewsArguments) -> Signal<NewsSearchItems, NoError> {
    let itemArguments = NewsSearchItemArguments(news: arguments)
    let previous = Atomic<[AnyHashable: (entry: AppearanceWrapperEntry<NewsSearchEntry>, item: NewsRow)]>(value: [:])
    let previousQuery = Atomic<String?>(value: nil)

    return combineLatest(queue: prepareQueue, results, appearanceSignal, presentation)
    |> map { results, appearance, presentation -> NewsSearchItems in
        let cache = previous.with { $0 }
        var next: [AnyHashable: (entry: AppearanceWrapperEntry<NewsSearchEntry>, item: NewsRow)] = [:]
        var items: [NewsRow] = []
        for entry in newsSearchEntries(results) {
            let index: Int
            let value: NewsPost
            switch entry {
            case let .post(entryIndex, entryPost):
                index = entryIndex
                value = entryPost
            }
            var post = value
            post.presentationScope = presentation.scope
            post.surface = .search
            post.displayMode = presentation.rowModes[post.identity] ?? presentation.mode
            post.locksDisplayMode = presentation.locksDisplayMode
            post.isTextExpanded = presentation.expandedText.contains(post.identity)
            let wrapped = AppearanceWrapperEntry(entry: NewsSearchEntry.post(index: index, post: post), appearance: appearance)
            let item: NewsRow
            if let cached = cache[wrapped.stableId], cached.entry == wrapped {
                item = cached.item
            } else {
                item = wrapped.entry.row(itemArguments, initialSize: initialSize.with { $0 })
            }
            next[wrapped.stableId] = (wrapped, item)
            items.append(item)
        }
        _ = previous.swap(next)
        let isNewQuery = previousQuery.swap(results?.query) != results?.query
        return NewsSearchItems(items: items, scrollsToTop: isNewQuery && !items.isEmpty)
    }
    |> deliverOnMainQueue
}
