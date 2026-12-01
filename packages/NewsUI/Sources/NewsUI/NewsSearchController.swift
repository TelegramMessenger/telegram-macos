import Cocoa
import Localization
import AvatarUI
import TGUIKit
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils

private let newsSearchLimit: Int32 = 50
private let newsSearchDelay: Double = 0.3

private enum NewsSearchResults: Equatable {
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
    let retry: () -> Void
}

private enum NewsSearchEntry: TableItemListNodeEntry {
    case post(index: Int, post: NewsPost)
    case status(index: Int, text: String, retry: Bool)

    var index: Int {
        switch self {
        case let .post(index, _), let .status(index, _, _):
            return index
        }
    }

    var stableId: AnyHashable {
        switch self {
        case let .post(_, post):
            return post.identity
        case .status:
            return "status"
        }
    }

    static func ==(lhs: NewsSearchEntry, rhs: NewsSearchEntry) -> Bool {
        switch lhs {
        case let .post(_, post):
            if case .post(_, post) = rhs {
                return true
            }
            return false
        case let .status(_, text, retry):
            if case .status(_, text, retry) = rhs {
                return true
            }
            return false
        }
    }

    static func <(lhs: NewsSearchEntry, rhs: NewsSearchEntry) -> Bool {
        return lhs.index < rhs.index
    }

    func item(_ arguments: NewsSearchItemArguments, initialSize: NSSize) -> TableRowItem {
        switch self {
        case let .post(_, post):
            return NewsPostRowItem(initialSize, stableId: stableId, context: arguments.news.context, post: post, isActive: false, hidesSeparator: false, feedback: nil, arguments: arguments.news)
        case let .status(_, text, hasRetry):
            return NewsEmptyRowItem(initialSize, stableId: stableId, text: text, actionTitle: hasRetry ? NewsEmptyAction.retryForYou.title : nil, action: hasRetry ? arguments.retry : nil)
        }
    }
}

private func newsSearchEntries(_ results: NewsSearchResults?) -> [NewsSearchEntry] {
    guard let results = results else {
        return []
    }
    switch results {
    case let .posts(_, posts):
        if posts.isEmpty {
            return [.status(index: 0, text: strings().newsSearchControllerNoResults, retry: false)]
        }
        return posts.enumerated().map { .post(index: $0.offset, post: $0.element) }
    case .failed:
        return [.status(index: 0, text: strings().newsSearchControllerLoadFailed, retry: true)]
    }
}

final class NewsSearchView: View {
    let tableView = TableView(frame: .zero)

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
        tableView.getBackgroundColor = {
            .clear
        }
        tableView.documentSubviewKeptAboveRows = { $0 is AvatarControl }
        tableView.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] _ in
            if let self { NewsMorphListPass.updateAvatars(table: self.tableView, animated: false) }
        }))
        addSubview(tableView)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        tableView.frame = bounds
    }
}

final class NewsSearchController: GenericViewController<NewsSearchView> {
    private let context: any AccountContextProtocol
    private let arguments: NewsArguments
    private let searchDisposable = MetaDisposable()
    private let transitionDisposable = MetaDisposable()
    private let resultsPromise = ValuePromise<NewsSearchResults?>(nil, ignoreRepeated: true)
    private let isLoadingPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    private var readTracking: NewsReadTracking?
    private var tracksReading = false

    func updateReadTracking(active: Bool, activity: Bool = false) {
        self.tracksReading = active
        self.readTracking?.update(table: active ? self.genericView.tableView : nil, activity: activity)
    }

    private var query: String = ""
    private struct Presentation: Equatable {
        var mode: NewsDisplayMode = .saved
        var rowModes: [String: NewsDisplayMode] = [:]
        var expandedText = Set<String>()
    }
    private let presentation = ValuePromise(Presentation(), ignoreRepeated: true)
    func updatePresentation(mode: NewsDisplayMode, rowModes: [String: NewsDisplayMode], expandedText: Set<String>) {
        presentation.set(Presentation(mode: mode, rowModes: rowModes, expandedText: expandedText))
    }

    var isLoading: Signal<Bool, NoError> {
        return isLoadingPromise.get()
    }

    init(context: any AccountContextProtocol, arguments: NewsArguments) {
        self.context = context
        self.arguments = arguments
        super.init()
        self.bar = .init(height: 0)
    }

    func request(_ text: String?) {
        let query = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard query != self.query else {
            return
        }
        self.query = query
        search()
    }

    private func search() {
        let query = self.query
        if query.isEmpty {
            searchDisposable.set(nil)
            isLoadingPromise.set(false)
            resultsPromise.set(nil)
            return
        }
        isLoadingPromise.set(true)
        let service = self.arguments.service
        let signal: Signal<NewsSearchResults, NoError> = (Signal<[EngineFeedEntry]?, NoError>.complete()
        |> delay(newsSearchDelay, queue: .mainQueue())
        |> then(service.search(query: query, limit: newsSearchLimit)))
        |> mapToSignal { entries -> Signal<NewsSearchResults, NoError> in
            guard let entries = entries else {
                return .single(.failed(query: query))
            }
            if entries.isEmpty {
                return .single(.posts(query: query, posts: []))
            }
            return newsSearchPosts(service: service, entries: entries)
            |> map { posts -> NewsSearchResults in
                return .posts(query: query, posts: posts)
            }
        }
        searchDisposable.set((signal |> deliverOnMainQueue).startStrict(next: { [weak self] results in
            guard let self = self, self.query == query else {
                return
            }
            self.isLoadingPromise.set(false)
            self.resultsPromise.set(results)
        }))
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        self.readTracking = NewsReadTracking(context: self.context, service: self.arguments.service, surface: .search)
        self.genericView.tableView.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] _ in
            guard let self, self.tracksReading else { return }
            self.readTracking?.update(table: self.genericView.tableView, activity: true)
        }))

        let initialSize = self.atomicSize
        let previous = Atomic<[AppearanceWrapperEntry<NewsSearchEntry>]?>(value: nil)
        let previousQuery = Atomic<String?>(value: nil)
        let arguments = NewsSearchItemArguments(news: self.arguments, retry: { [weak self] in
            self?.search()
        })

        let transition: Signal<TableUpdateTransition, NoError> = combineLatest(queue: prepareQueue, resultsPromise.get(), appearanceSignal, presentation.get())
        |> map { results, appearance, presentation -> TableUpdateTransition in
            let entries = newsSearchEntries(results).map { entry -> AppearanceWrapperEntry<NewsSearchEntry> in
                if case let .post(index, value) = entry {
                    var post = value
                    post.presentationScope = 2
                    post.surface = .search
                    post.displayMode = presentation.rowModes[post.identity] ?? presentation.mode
                    post.isTextExpanded = presentation.expandedText.contains(post.identity)
                    return AppearanceWrapperEntry(entry: .post(index: index, post: post), appearance: appearance)
                }
                return AppearanceWrapperEntry(entry: entry, appearance: appearance)
            }
            let left = previous.swap(entries) ?? []
            let isNewQuery = previousQuery.swap(results?.query) != results?.query
            let (removed, inserted, updated) = proccessEntriesWithoutReverse(left, right: entries) { entry -> TableRowItem in
                let size = initialSize.with { $0 }
                let item = entry.entry.item(arguments, initialSize: size)
                _ = item.makeSize(size.width)
                item.premeasuredWidth = size.width
                return item
            }
            return TableUpdateTransition(deleted: removed, inserted: inserted, updated: updated, animated: false, state: isNewQuery && !entries.isEmpty ? .up(false) : .none(nil), grouping: false)
        }
        |> deliverOnMainQueue

        transitionDisposable.set(transition.startStrict(next: { [weak self] transition in
            if let table = self?.genericView.tableView { NewsMorphListPass.merge(table: table, transition: transition) }
            if let self, self.tracksReading { self.readTracking?.update(table: self.genericView.tableView) }
            self?.readyOnce()
        }))
    }

    deinit {
        self.readTracking?.finish()
        searchDisposable.dispose()
        transitionDisposable.dispose()
    }
}
