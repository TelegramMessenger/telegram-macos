import Cocoa
import LoomCore
import LoomUI
import SwiftSignalKit
import TGUIKit

enum NewsListLoomLibrary {
    final class Page {
        enum Refresh {
            static let activationDistance: CGFloat = 13.5

            case idle
            case pull(gap: CGFloat)
            case loading(at: CFTimeInterval)
            case finishing(at: CFTimeInterval)

            var phase: String {
                switch self {
                case .idle: return "idle"
                case .pull: return "pull"
                case .loading: return "loading"
                case .finishing: return "finishing"
                }
            }
        }

        private struct Jump {
            var active: Bool
            let height: CGFloat
            let cut: CGFloat
            let skeleton: Value
        }

        private struct Fade {
            let id: Int
            let documentY: Double
            let at: CFTimeInterval
            let skeleton: Value
        }

        private static let edgeExtension: CGFloat = 20
        private static let jumpDuration: Double = 0.5
        private static let fadeDuration: Double = 0.25

        let tab: Int
        let feed: NewsFeedList
        private let pill = ValuePromise<Value>(.null, ignoreRepeated: true)
        private let chrome = ValuePromise<Value>(.null, ignoreRepeated: true)
        private let edge = ValuePromise<Value>(.null, ignoreRepeated: true)
        private let refresh = ValuePromise<Value>(.null, ignoreRepeated: true)
        private var pillUnreadAbove: Int?
        private var shownPillUnreadAbove: Int?
        private var refreshState: Refresh = .idle
        private var edgeDistance: CGFloat = 0
        private var farFromTop = false
        private var jump: Jump?
        private var fades: [Fade] = []
        private var fadeCount = 0
        private let jumpDisposable = MetaDisposable()
        private let bobDisposable = MetaDisposable()
        private let wobbleDisposable = MetaDisposable()
        private var bobbing = false
        private var wobbling = false
        private var fadeTimers: [Int: Disposable] = [:]
        private var lastSize = NSZeroSize

        var topInset: CGFloat = 0 {
            didSet {
                guard topInset != oldValue else {
                    return
                }
                var insets = feed.contentInsets
                insets.top = topInset
                feed.contentInsets = insets
                feed.scrollToTop(animated: false)
                updateEdgeVisibility()
            }
        }

        init(tab: Int, surface: NewsLoomSurface) {
            self.tab = tab
            self.feed = NewsFeedList(scope: tab, scrollId: "feed\(tab)", surface: surface)
            publishPill(animated: false)
            publishChrome()
            publishEdge(previous: 0, canAnimate: false)
            publishRefresh()
            feed.insetsChanged = { [weak self] in
                self?.publishChrome()
            }
            feed.addScroll { [weak self] in
                guard let self else {
                    return
                }
                self.updateEdgeVisibility()
                if !self.fades.isEmpty {
                    self.publishChrome()
                }
            }
        }

        deinit {
            jumpDisposable.dispose()
            bobDisposable.dispose()
            wobbleDisposable.dispose()
            for timer in fadeTimers.values {
                timer.dispose()
            }
        }

        func viewResized() {
            let size = feed.frame.size
            guard size != lastSize else {
                return
            }
            lastSize = size
            feed.layoutChanged()
            updateEdgeVisibility()
        }

        func remeasureOffscreenRows() {
            lastSize = feed.frame.size
            feed.remeasureOffscreenRows()
            updateEdgeVisibility()
        }

        func merge(_ transition: NewsFeedUpdate, revealing revealed: AnyHashable? = nil) {
            feed.merge(transition, revealing: revealed)
            if case .saveVisible = transition.scroll {
                updateEdgeVisibility(immediately: true)
            }
        }

        var unreadAbove: Int? {
            pillUnreadAbove
        }

        func updatePill(unreadAbove: Int?, animated: Bool) {
            pillUnreadAbove = unreadAbove
            publishPill(animated: animated)
        }

        func setRefresh(_ state: Refresh) {
            let covered = isRefreshOverlayVisible
            let wasLoading = Page.isLoading(refreshState)
            let isLoading = Page.isLoading(state)
            if wasLoading != isLoading {
                restartLoadingMotion(loading: isLoading)
            }
            refreshState = state
            publishRefresh()
            if covered != isRefreshOverlayVisible {
                publishPill(animated: covered)
            }
        }

        private static func isLoading(_ state: Refresh) -> Bool {
            if case .loading = state {
                return true
            }
            return false
        }

        private func restartLoadingMotion(loading: Bool) {
            bobbing = false
            wobbling = false
            bobDisposable.set(nil)
            wobbleDisposable.set(nil)
            guard loading else {
                return
            }
            bobDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(0.2, queue: .mainQueue())).startStrict(next: { [weak self] _ in
                self?.bobbing = true
                self?.publishRefresh()
            }))
            wobbleDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(0.3, queue: .mainQueue())).startStrict(next: { [weak self] _ in
                self?.wobbling = true
                self?.publishRefresh()
            }))
        }

        func slideForJump(cut: CGFloat, completion: @escaping () -> Void) {
            endJumpSlide()
            let height = feed.frame.height
            guard height > cut, feed.view != nil else {
                completion()
                return
            }
            let skeleton = NewsShimmerMetrics().skeleton(width: feed.frame.width, height: max(0, height - topInset))
            jump = Jump(active: false, height: height, cut: cut, skeleton: skeleton)
            publishChrome()
            feed.view?.updateNow()
            jump?.active = true
            publishChrome()
            jumpDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(Page.jumpDuration, queue: .mainQueue())).startStrict(next: { _ in
                completion()
            }))
        }

        func endJumpSlide() {
            jumpDisposable.set(nil)
            guard jump != nil else {
                return
            }
            jump = nil
            publishChrome()
        }

        func fadeOutSkeleton(frame: NSRect) {
            guard feed.view != nil else {
                return
            }
            fadeCount += 1
            let id = fadeCount
            let skeleton = NewsShimmerMetrics().skeleton(width: frame.width, height: frame.height)
            fades.append(Fade(id: id, documentY: Double(frame.minY), at: CACurrentMediaTime(), skeleton: skeleton))
            publishChrome()
            fadeTimers[id] = (Signal<Void, NoError>.single(Void()) |> delay(Page.fadeDuration, queue: .mainQueue())).startStrict(next: { [weak self] _ in
                guard let self else {
                    return
                }
                self.fadeTimers.removeValue(forKey: id)?.dispose()
                self.fades.removeAll { $0.id == id }
                self.publishChrome()
            })
        }

        private func updateEdgeVisibility(immediately: Bool = false) {
            let scrolled = feed.documentOffset.y + topInset
            let far = scrolled > max(1, feed.frame.height) * 3
            if far != farFromTop {
                farFromTop = far
                publishPill(animated: !immediately && feed.view?.window != nil)
            }
            let distance = min(Page.edgeExtension, max(0, scrolled))
            let previous = edgeDistance
            guard immediately || distance != previous else {
                return
            }
            edgeDistance = distance
            publishEdge(previous: previous, canAnimate: !immediately && feed.view?.window != nil)
        }

        func subscribePill(_ update: @escaping (Value) -> Void) -> () -> Void {
            let subscription = pill.get().start(next: update)
            return { subscription.dispose() }
        }

        func subscribeChrome(_ update: @escaping (Value) -> Void) -> () -> Void {
            let subscription = chrome.get().start(next: update)
            return { subscription.dispose() }
        }

        func subscribeEdge(_ update: @escaping (Value) -> Void) -> () -> Void {
            let subscription = edge.get().start(next: update)
            return { subscription.dispose() }
        }

        func subscribeRefresh(_ update: @escaping (Value) -> Void) -> () -> Void {
            let subscription = refresh.get().start(next: update)
            return { subscription.dispose() }
        }

        private var isRefreshOverlayVisible: Bool {
            if case .idle = refreshState {
                return false
            }
            return true
        }

        private func pillRecord(unreadAbove: Int?, phase: String, animated: Bool) -> Value {
            return .record([
                "unreadAbove": unreadAbove.map(Value.int) ?? .null,
                "far": .bool(farFromTop),
                "phase": .string(phase),
                "animated": .bool(animated),
            ])
        }

        private func publishPill(animated: Bool) {
            let shown = isRefreshOverlayVisible ? nil : pillUnreadAbove
            if let previous = shownPillUnreadAbove, shown == nil, !animated {
                pill.set(pillRecord(unreadAbove: previous, phase: "idle", animated: false))
                feed.view?.updateNow()
            }
            shownPillUnreadAbove = shown
            pill.set(pillRecord(unreadAbove: pillUnreadAbove, phase: refreshState.phase, animated: animated))
        }

        private var refreshValue: Value {
            switch refreshState {
            case .idle:
                return refreshRecord()
            case let .pull(gap):
                return refreshRecord(gap: gap)
            case let .loading(at), let .finishing(at):
                return refreshRecord(at: at)
            }
        }

        private func refreshRecord(gap: CGFloat = 0, at: CFTimeInterval = 0) -> Value {
            return .record([
                "phase": .string(refreshState.phase),
                "gap": .double(Double(gap)),
                "threshold": .double(Double(Refresh.activationDistance)),
                "at": .double(at),
                "bob": .bool(bobbing),
                "wobble": .bool(wobbling),
            ])
        }

        private var jumpValue: Value {
            guard let jump else {
                return .null
            }
            return .record(["active": .bool(jump.active), "height": .double(Double(jump.height)), "cut": .double(Double(jump.cut)), "skeleton": jump.skeleton])
        }

        private func publishChrome() {
            let fadeValues: [Value] = fades.map { fade in
                .record(["id": .int(fade.id), "documentY": .double(fade.documentY), "at": .double(fade.at), "skeleton": fade.skeleton])
            }
            chrome.set(.record([
                "top": .double(Double(topInset)),
                "bottom": .double(Double(feed.contentInsets.bottom)),
                "blur": .bool(System.blurEnabled),
                "jump": jumpValue,
                "fades": .list(fadeValues),
                "offset": .double(fades.isEmpty ? 0 : Double(feed.documentOffset.y)),
            ]))
        }

        private func publishEdge(previous: CGFloat, canAnimate: Bool) {
            NewsFeedTrace.log("edge distance \(edgeDistance) previous \(previous) canAnimate \(canAnimate) offset \(feed.documentOffset.y) top \(topInset)")
            edge.set(.record([
                "distance": .double(Double(edgeDistance)),
                "previous": .double(Double(canAnimate ? previous : edgeDistance)),
                "extent": .double(Double(Page.edgeExtension)),
                "canAnimate": .bool(canAnimate),
            ]))
        }

        private func publishRefresh() {
            refresh.set(refreshValue)
        }
    }

    static func pillAccessibilityLabel(_ title: String) -> Value {
        .string(TGUIKitAccessibility.trimmingTrailingChevron(title))
    }
}
