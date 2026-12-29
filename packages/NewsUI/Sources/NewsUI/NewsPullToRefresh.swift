import Foundation
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import PlatformServices

final class NewsPullToRefresh {
    private struct PageReference {
        weak var value: NewsFeedPage?
    }

    private static let source = LoomScreenSource.bundled(id: "news.refresh.gesture", bundle: .module)
    private let session: LoomRule
    private var pages: [Int: PageReference] = [:]
    private var nextPage = 0
    private let loadingDisposable = MetaDisposable()

    var canPull: (NewsFeedList) -> Bool = { _ in false }
    var refresh: (NewsFeedList) -> Void = { _ in }
    var refreshing: (NewsFeedList) -> Signal<Bool, NoError> = { _ in .single(false) }
    var impact: (NewsFeedList) -> Void = { _ in }

    init?() {
        guard let document = try? Self.source.bundledDocument() else { return nil }
        session = LoomRule(document: document, trust: .app)
        session.onEmit = { [weak self] in self?.receive($0, $1) }
    }

    deinit { loadingDisposable.dispose() }

    func holds(_ tableView: NewsFeedList) -> Bool {
        guard let id = session.value(of: "shownPage")?.asInt, pages[id]?.value?.feed === tableView else { return false }
        return session.value(of: "phase") != .string("idle")
    }

    func attach(_ page: NewsFeedPage, baseInset: CGFloat) {
        pages = pages.filter { $0.value.value != nil }
        let id = nextPage
        nextPage += 1
        pages[id] = PageReference(value: page)
        let key = Value.int(id)
        page.feed.addScroll { [weak self, weak page] in
            guard let self, let page, self.session.value(of: "phase") == .string("idle"),
                  self.session.value(of: "armedPage") == key || self.session.value(of: "shownPage") == key else { return }
            let offset = page.feed.documentOffset.y + baseInset
            self.session.handle("scrollPull", [key, .double(offset), .bool(offset < 0 && self.canPull(page.feed))])
        }
        page.feed.addLiveScroll(started: { [weak self, weak page] in
            guard let self, let page else { return }
            self.session.handle("beginPull", [key, .double(page.feed.documentOffset.y + baseInset)])
        }, ended: { [weak self] in
            self?.session.handle("endPull", [])
        })
    }

    private func receive(_ name: String, _ args: [Value]) {
        guard let key = args.first, let id = key.asInt else { return }
        guard let page = pages[id]?.value else {
            pages[id] = nil
            if name != "dismissDrop" {
                loadingDisposable.set(nil)
                session.handle("removePullPage", [key])
            }
            return
        }
        switch name {
        case "dismissDrop":
            page.setRefresh(.idle)
        case "showPull":
            guard let gap = args.dropFirst().first?.asFiniteDouble else { return }
            page.setRefresh(.pull(gap: gap))
        case "loadFeed":
            Platform.current.haptics.perform(.alignment, performanceTime: .drawCompleted)
            page.setRefresh(.loading(at: PlatformClock.now))
            refresh(page.feed)
            loadingDisposable.set((refreshing(page.feed) |> deliverOnMainQueue).startStrict(next: { [weak self] active in
                self?.session.handle("refreshingChanged", [key, .bool(active)])
            }))
        case "finishDrop":
            loadingDisposable.set(nil)
            page.setRefresh(.finishing(at: PlatformClock.now))
        case "landDrop":
            page.setRefresh(.idle)
            impact(page.feed)
        default:
            break
        }
    }
}
