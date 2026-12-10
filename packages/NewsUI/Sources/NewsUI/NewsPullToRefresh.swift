import Cocoa
import SwiftSignalKit

final class NewsPullToRefresh {
    enum Phase {
        case idle
        case loading
        case finishing
    }

    static let threshold: CGFloat = NewsListLoomLibrary.Page.Refresh.activationDistance
    private static let armTolerance: CGFloat = 8
    private static let minLoading: Double = 1.2
    private static let maxLoading: Double = 8.0
    private static let finishDuration: Double = 0.2

    private(set) var phase: Phase = .idle
    private weak var page: NewsListLoomLibrary.Page?
    private var isDragging: Bool = false
    private weak var armedFeedTable: NewsFeedList?
    private var startedAt: CFTimeInterval = 0
    private let loadingDisposable = MetaDisposable()
    private let finishDisposable = MetaDisposable()

    var canPull: (NewsFeedList) -> Bool = { _ in false }
    var refresh: (NewsFeedList) -> Void = { _ in }
    var refreshing: (NewsFeedList) -> Signal<Bool, NoError> = { _ in .single(false) }
    var impact: (NewsFeedList) -> Void = { _ in }

    deinit {
        loadingDisposable.dispose()
        finishDisposable.dispose()
    }

    func holds(_ tableView: NewsFeedList) -> Bool {
        return phase != .idle && page?.feed === tableView
    }

    func attach(_ page: NewsListLoomLibrary.Page, baseInset: CGFloat) {
        let tableView = page.feed
        tableView.addScroll { [weak self, weak page] in
            if let self = self, let page = page {
                self.scrolled(page, baseInset: baseInset)
            }
        }
        tableView.addLiveScroll(started: { [weak self, weak tableView] in
            guard let self = self, let tableView = tableView else {
                return
            }
            self.isDragging = true
            self.armedFeedTable = self.offsetBelowTop(tableView, baseInset: baseInset) <= NewsPullToRefresh.armTolerance ? tableView : nil
        }, ended: { [weak self] in
            self?.isDragging = false
        })
    }

    private func offsetBelowTop(_ tableView: NewsFeedList, baseInset: CGFloat) -> CGFloat {
        return tableView.liveDocumentOffset.y + baseInset
    }

    private func scrolled(_ page: NewsListLoomLibrary.Page, baseInset: CGFloat) {
        let tableView = page.feed
        let gap = max(0, -offsetBelowTop(tableView, baseInset: baseInset))
        if phase != .idle {
            return
        }
        if armedFeedTable === tableView, offsetBelowTop(tableView, baseInset: baseInset) > NewsPullToRefresh.armTolerance {
            armedFeedTable = nil
        }
        guard gap > 0.5, armedFeedTable === tableView, canPull(tableView) else {
            if self.page === page {
                page.setRefresh(.idle)
                self.page = nil
            }
            return
        }
        if self.page !== page {
            self.page?.setRefresh(.idle)
            self.page = page
        }
        page.setRefresh(.pull(gap: gap))
        if gap >= NewsPullToRefresh.threshold, isDragging {
            startLoading(page)
        }
    }

    private func startLoading(_ page: NewsListLoomLibrary.Page) {
        phase = .loading
        self.page = page
        armedFeedTable = nil
        startedAt = CACurrentMediaTime()
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted)
        page.setRefresh(.loading(at: startedAt))
        refresh(page.feed)
        let minElapsed: Signal<Bool, NoError> = Signal<Bool, NoError>.single(false) |> then(Signal<Bool, NoError>.single(true) |> delay(NewsPullToRefresh.minLoading, queue: .mainQueue()))
        let withinCap: Signal<Bool, NoError> = Signal<Bool, NoError>.single(true) |> then(Signal<Bool, NoError>.single(false) |> delay(NewsPullToRefresh.maxLoading, queue: .mainQueue()))
        let done: Signal<Bool, NoError> = combineLatest(queue: .mainQueue(), minElapsed, refreshing(page.feed), withinCap)
        |> filter { (value: (Bool, Bool, Bool)) -> Bool in
            return !value.2 || (value.0 && !value.1)
        }
        |> map { _ -> Bool in
            return true
        }
        |> take(1)
        loadingDisposable.set((done |> deliverOnMainQueue).startStrict(next: { [weak self, weak page] _ in
            guard let self = self, self.phase == .loading else {
                return
            }
            guard let page = page else {
                self.phase = .idle
                return
            }
            self.finish(page)
        }))
    }

    private func finish(_ page: NewsListLoomLibrary.Page) {
        phase = .finishing
        page.setRefresh(.finishing(at: CACurrentMediaTime()))
        finishDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(NewsPullToRefresh.finishDuration, queue: .mainQueue())).startStrict(next: { [weak self, weak page] _ in
            guard let self = self else {
                return
            }
            guard let page = page else {
                self.phase = .idle
                return
            }
            self.land(page)
        }))
    }

    private func land(_ page: NewsListLoomLibrary.Page) {
        phase = .idle
        self.page = nil
        page.setRefresh(.idle)
        impact(page.feed)
    }
}
