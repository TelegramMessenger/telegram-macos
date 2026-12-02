import Cocoa
import LoomCore
import LoomUI
import SwiftSignalKit
import TGUIKit

enum NewsListLoomLibrary {
    final class Page {
        enum Refresh {
            case idle
            case pull(NewsRefreshPresentation)
            case loading(at: CFTimeInterval)
            case finishing(at: CFTimeInterval)
        }

        private struct Jump {
            var active: Bool
            var animated: Bool
            let distance: Double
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
        private var pillTitle: String?
        private var shownPillTitle: String?
        private var pillVisible = false
        private var refreshState: Refresh = .idle
        private var edgeVisibility: CGFloat = 0
        private var edgeAnimated = false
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
            publishEdge()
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

        func updatePill(title: String?, animated: Bool) {
            pillTitle = title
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
            let distance = max(0, height - cut)
            guard distance > 0, feed.view != nil else {
                completion()
                return
            }
            let skeleton = NewsShimmerMetrics().skeleton(width: feed.frame.width, height: max(0, height - topInset))
            jump = Jump(active: false, animated: false, distance: Double(distance), skeleton: skeleton)
            publishChrome()
            feed.view?.updateNow()
            jump?.active = true
            jump?.animated = true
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
                self.fadeTimers.removeValue(forKey: id)
                self.fades.removeAll { $0.id == id }
                self.publishChrome()
            })
        }

        private func updateEdgeVisibility(immediately: Bool = false) {
            let scrolled = feed.documentOffset.y + topInset
            let visibility = min(1, max(0, scrolled / Page.edgeExtension))
            guard immediately || visibility != edgeVisibility else {
                return
            }
            let hasWindow = feed.view?.window != nil
            edgeAnimated = !immediately && hasWindow && abs(visibility - edgeVisibility) > 0.5
            edgeVisibility = visibility
            publishEdge()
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

        private func pillRecord(title: String?, refreshing: Bool, animated: Bool) -> Value {
            return .record([
                "title": title.map(Value.string) ?? .null,
                "label": .string(title.map { TGUIKitAccessibility.trimmingTrailingChevron($0) } ?? ""),
                "refreshing": .bool(refreshing),
                "animated": .bool(animated),
            ])
        }

        private func publishPill(animated: Bool) {
            let covered = isRefreshOverlayVisible
            let visible = pillTitle != nil && !covered
            if let pillTitle, visible {
                shownPillTitle = pillTitle
            }
            if pillVisible, !visible, !animated {
                pill.set(pillRecord(title: shownPillTitle, refreshing: false, animated: false))
                feed.view?.updateNow()
            }
            pillVisible = visible
            pill.set(pillRecord(title: pillTitle, refreshing: covered, animated: animated))
        }

        private var refreshValue: Value {
            switch refreshState {
            case .idle:
                return refreshRecord(phase: "idle", progress: 0, ring: 0, scale: 1, opacity: 1, at: 0)
            case let .pull(presentation):
                return refreshRecord(phase: "pull", progress: presentation.progress, ring: presentation.ringOpacity, scale: presentation.scale, opacity: presentation.opacity, at: 0)
            case let .loading(at):
                return refreshRecord(phase: "loading", progress: 1, ring: 1, scale: 1, opacity: 1, at: at)
            case let .finishing(at):
                return refreshRecord(phase: "finishing", progress: 1, ring: 0, scale: 1, opacity: 1, at: at)
            }
        }

        private func refreshRecord(phase: String, progress: CGFloat, ring: CGFloat, scale: CGFloat, opacity: CGFloat, at: CFTimeInterval) -> Value {
            return .record([
                "phase": .string(phase),
                "progress": .double(Double(progress)),
                "ring": .double(Double(ring)),
                "scale": .double(Double(scale)),
                "opacity": .double(Double(opacity)),
                "at": .double(at),
                "bob": .bool(bobbing),
                "wobble": .bool(wobbling),
            ])
        }

        private var jumpValue: Value {
            guard let jump else {
                return .record(["active": .bool(false), "animated": .bool(false), "distance": .double(0), "skeleton": .null])
            }
            return .record(["active": .bool(jump.active), "animated": .bool(jump.animated), "distance": .double(jump.distance), "skeleton": jump.skeleton])
        }

        private func publishChrome() {
            let offset = feed.documentOffset.y
            let fadeValues: [Value] = fades.map { fade in
                .record(["id": .int(fade.id), "y": .double(fade.documentY - Double(offset)), "at": .double(fade.at), "skeleton": fade.skeleton])
            }
            chrome.set(.record([
                "top": .double(Double(topInset)),
                "bottom": .double(Double(feed.contentInsets.bottom)),
                "blur": .bool(System.blurEnabled),
                "jump": jumpValue,
                "fades": .list(fadeValues),
            ]))
        }

        private func publishEdge() {
            NewsFeedTrace.log("edge \(edgeVisibility) animated \(edgeAnimated) offset \(feed.documentOffset.y) top \(topInset)")
            edge.set(.record(["visible": .double(Double(edgeVisibility)), "animated": .bool(edgeAnimated)]))
        }

        private func publishRefresh() {
            refresh.set(refreshValue)
        }
    }
}
