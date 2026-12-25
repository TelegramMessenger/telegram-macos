import Foundation
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import NewsRules

final class NewsFeedPage {
    static let sources: [(String, KeyPath<NewsFeedPage, ValuePromise<Value>>)] = [
            ("pill", \.pill),
            ("chrome", \.chrome),
            ("edge", \.edge),
            ("refresh", \.refresh),
        ]

        enum Refresh {
            case idle
            case pull(gap: CGFloat)
            case loading(at: TimeInterval)
            case finishing(at: TimeInterval)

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
            let at: TimeInterval
            let skeleton: Value
        }

        private static let edgeExtension: CGFloat = 20
        private static let jumpDuration: Double = 0.5
        private static let fadeDuration: Double = 0.25

        let tab: Int
        let feed: NewsFeedList
        let pill = ValuePromise<Value>(.null, ignoreRepeated: true)
        let chrome = ValuePromise<Value>(.null, ignoreRepeated: true)
        let edge = ValuePromise<Value>(.null, ignoreRepeated: true)
        let refresh = ValuePromise<Value>(.null, ignoreRepeated: true)
        private(set) var unreadAbove: Int?
        private var shownPillUnreadAbove: Int?
        private var refreshState: Refresh = .idle
        private var edgeDistance: CGFloat = 0
        private var farFromTop = false
        private var jump: Jump?
        private var fades: [Fade] = []
        private var fadeCount = 0
        private let jumpDisposable = MetaDisposable()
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

        init(tab: Int, surface: NewsLoomSurface, keyOffset: Int = 0) {
            self.tab = tab
            self.feed = NewsFeedList(scope: tab, scrollId: "feed\(tab)", surface: surface, keyOffset: keyOffset)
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

        func updatePill(unreadAbove: Int?, animated: Bool) {
            self.unreadAbove = unreadAbove
            publishPill(animated: animated)
        }

        func setRefresh(_ state: Refresh) {
            let covered = isRefreshOverlayVisible
            refreshState = state
            publishRefresh()
            if covered != isRefreshOverlayVisible {
                publishPill(animated: covered)
            }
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
            jumpDisposable.set(newsAfter(Self.jumpDuration, completion))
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
            fades.append(Fade(id: id, documentY: Double(frame.minY), at: PlatformClock.now, skeleton: skeleton))
            publishChrome()
            fadeTimers[id] = newsAfter(Self.fadeDuration) { [weak self] in
                guard let self else {
                    return
                }
                self.fadeTimers.removeValue(forKey: id)?.dispose()
                self.fades.removeAll { $0.id == id }
                self.publishChrome()
            }
        }

        private func updateEdgeVisibility(immediately: Bool = false) {
            let scrolled = feed.documentOffset.y + topInset
            let far = scrolled > max(1, feed.frame.height) * 3
            if far != farFromTop {
                farFromTop = far
                publishPill(animated: !immediately && feed.view?.window != nil)
            }
            let distance = min(Self.edgeExtension, max(0, scrolled))
            let previous = edgeDistance
            guard immediately || distance != previous else {
                return
            }
            edgeDistance = distance
            publishEdge(previous: previous, canAnimate: !immediately && feed.view?.window != nil)
        }

        func subscribe(_ source: KeyPath<NewsFeedPage, ValuePromise<Value>>, update: @escaping (Value) -> Void) -> () -> Void {
            let subscription = self[keyPath: source].get().start(next: update)
            return { subscription.dispose() }
        }

        private var isRefreshOverlayVisible: Bool { refreshState.phase != "idle" }

        private func pillRecord(unreadAbove: Int?, phase: String, animated: Bool) -> Value {
            return .record([
                "unreadAbove": unreadAbove.map(Value.int) ?? .null,
                "far": .bool(farFromTop),
                "phase": .string(phase),
                "animated": .bool(animated),
            ])
        }

        private func publishPill(animated: Bool) {
            let shown = isRefreshOverlayVisible ? nil : unreadAbove
            if let previous = shownPillUnreadAbove, shown == nil, !animated {
                pill.set(pillRecord(unreadAbove: previous, phase: "idle", animated: false))
                feed.view?.updateNow()
            }
            shownPillUnreadAbove = shown
            pill.set(pillRecord(unreadAbove: unreadAbove, phase: refreshState.phase, animated: animated))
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
                "extent": .double(Double(Self.edgeExtension)),
                "canAnimate": .bool(canAnimate),
            ]))
        }

        private func publishRefresh() {
            var gap: CGFloat = 0
            var at: TimeInterval = 0
            switch refreshState {
            case .idle:
                break
            case let .pull(distance):
                gap = distance
            case let .loading(start), let .finishing(start):
                at = start
            }
            refresh.set(.record([
                "phase": .string(refreshState.phase),
                "gap": .double(Double(gap)),
                "at": .double(at),
            ]))
        }
}
