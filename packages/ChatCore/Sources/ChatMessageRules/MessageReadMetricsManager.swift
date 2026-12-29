import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramContext

public struct ReadTimeSlice: Equatable {
    public var totalMs: Int
    public var activeMs: Int

    public init(totalMs: Int, activeMs: Int) {
        self.totalMs = totalMs
        self.activeMs = activeMs
    }

    public static func between(_ start: TimeInterval, _ end: TimeInterval, activeUntil: TimeInterval) -> ReadTimeSlice {
        let elapsed = max(0, end - start)
        let active = max(0, min(end, activeUntil) - start)
        return ReadTimeSlice(totalMs: Int(elapsed * 1000), activeMs: Int(min(active, elapsed) * 1000))
    }
}

public final class MessageReadMetricsManager {

    public struct VisibleMessageInfo {
        public let messageId: EngineMessage.Id
        public let itemHeight: CGFloat
        public let visibleRect: NSRect
        public let viewportHeight: CGFloat
        let visibleRanges: [Range<CGFloat>]?
        public init(messageId: EngineMessage.Id, itemHeight: CGFloat, visibleRect: NSRect, viewportHeight: CGFloat) {
            self.init(messageId: messageId, itemHeight: itemHeight, visibleRect: visibleRect, viewportHeight: viewportHeight, visibleRanges: nil)
        }

        init(messageId: EngineMessage.Id, itemHeight: CGFloat, visibleRect: NSRect, viewportHeight: CGFloat, visibleRanges: [Range<CGFloat>]?) {
            self.messageId = messageId
            self.itemHeight = itemHeight
            self.visibleRect = visibleRect
            self.viewportHeight = viewportHeight
            self.visibleRanges = visibleRanges
        }
    }

    private struct MessageTrackingState {
        public let viewId: Int64
        public let messageId: EngineMessage.Id
        public var startTime: TimeInterval
        public var accumulatedTimeMs: Int
        public var accumulatedActiveTimeMs: Int
        public var lastTickTime: TimeInterval
        public var postHeight: CGFloat
        public var viewportHeight: CGFloat
        public var seenTop: CGFloat
        public var seenBottom: CGFloat
        var seenRanges: [Range<CGFloat>]?
        let attribution: EngineFeedAttribution?
        public var confirmed: Bool
        public var startGraceTimer: SwiftSignalKit.Timer?
        public var endGraceTimer: SwiftSignalKit.Timer?
    }

    private let context: any AccountContextProtocol
    private let peerId: EnginePeer.Id

    private var trackingStates: [EngineMessage.Id: MessageTrackingState] = [:]
    private var pendingMetrics: [TelegramMessageReadMetric] = []
    public var attribution: (EngineMessage.Id) -> EngineFeedAttribution? = { _ in nil }
    public var surface: EngineFeedSurface?

    private var batchTimer: SwiftSignalKit.Timer?
    private var finalizeTimer: SwiftSignalKit.Timer?
    private let trackingLimit: TimeInterval = 300

    private var lastUserActivityTime: TimeInterval = Date.timeIntervalSinceReferenceDate
    private let userActivityTimeout: TimeInterval = 15.0
    private var isGloballyPaused: Bool = false

    public init(context: any AccountContextProtocol, peerId: EnginePeer.Id) {
        self.context = context
        self.peerId = peerId
    }

    deinit {
        finalizeTimer?.invalidate()
        batchTimer?.invalidate()
        for (_, state) in trackingStates {
            state.startGraceTimer?.invalidate()
            state.endGraceTimer?.invalidate()
        }
    }

    public func updateVisibleMessages(_ messages: [VisibleMessageInfo]) {
        guard !isGloballyPaused else { return }
        let currentIds = Set(messages.map { $0.messageId })

        for info in messages {
            let attribution = self.attribution(info.messageId)
            if let existing = trackingStates[info.messageId], existing.attribution != attribution {
                finalizeTracking(messageId: info.messageId)
            }
            if var state = trackingStates[info.messageId] {
                if state.endGraceTimer != nil {
                    state.endGraceTimer?.invalidate()
                    state.endGraceTimer = nil
                }
                state.seenTop = min(state.seenTop, info.visibleRect.minY)
                state.seenBottom = max(state.seenBottom, info.visibleRect.maxY)
                if let visibleRanges = info.visibleRanges {
                    var merged: [Range<CGFloat>] = []
                    for range in ((state.seenRanges ?? []) + visibleRanges).sorted(by: { $0.lowerBound < $1.lowerBound }) {
                        if let last = merged.last, last.upperBound >= range.lowerBound {
                            merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
                        } else {
                            merged.append(range)
                        }
                    }
                    state.seenRanges = merged
                }
                trackingStates[info.messageId] = state
            } else {
                beginTracking(info, attribution: attribution)
            }
        }

        for (messageId, state) in trackingStates {
            if !currentIds.contains(messageId) && state.endGraceTimer == nil {
                startEndGrace(for: messageId)
            }
        }
    }

    public func recordUserActivity() {
        let now = Date.timeIntervalSinceReferenceDate
        if !isGloballyPaused {
            accumulateAll(until: now)
        }
        lastUserActivityTime = now
    }

    private func accumulate(_ state: inout MessageTrackingState, until now: TimeInterval) {
        let slice = ReadTimeSlice.between(state.lastTickTime, now, activeUntil: lastUserActivityTime + userActivityTimeout)
        state.accumulatedTimeMs += slice.totalMs
        state.accumulatedActiveTimeMs += slice.activeMs
        state.lastTickTime = now
    }

    private func accumulateAll(until now: TimeInterval) {
        for (id, var state) in trackingStates where state.confirmed {
            accumulate(&state, until: now)
            trackingStates[id] = state
        }
    }

    public func pause() {
        guard !isGloballyPaused else { return }
        isGloballyPaused = true
        accumulateAll(until: Date.timeIntervalSinceReferenceDate)
        finalizeTimer?.invalidate()
        finalizeTimer = nil
    }

    public func resume() {
        guard isGloballyPaused else { return }
        isGloballyPaused = false
        let now = Date.timeIntervalSinceReferenceDate
        for (id, var state) in trackingStates {
            if state.confirmed {
                state.lastTickTime = now
                trackingStates[id] = state
            }
        }
        scheduleFinalizeTimer()
    }

    public func finalizeAll() {
        let ids = Array(trackingStates.keys)
        for id in ids {
            finalizeTracking(messageId: id)
        }
        flushBatch()
    }

    private func beginTracking(_ info: VisibleMessageInfo, attribution: EngineFeedAttribution?) {
        let messageId = info.messageId
        var state = MessageTrackingState(
            viewId: Int64.random(in: Int64.min...Int64.max),
            messageId: messageId,
            startTime: 0,
            accumulatedTimeMs: 0,
            accumulatedActiveTimeMs: 0,
            lastTickTime: 0,
            postHeight: info.itemHeight,
            viewportHeight: info.viewportHeight,
            seenTop: info.visibleRect.minY,
            seenBottom: info.visibleRect.maxY,
            seenRanges: info.visibleRanges,
            attribution: attribution,
            confirmed: false,
            startGraceTimer: nil,
            endGraceTimer: nil
        )

        let timer = SwiftSignalKit.Timer(timeout: 0.3, repeat: false, completion: { [weak self] in
            self?.confirmTracking(messageId: messageId)
        }, queue: .mainQueue())
        state.startGraceTimer = timer
        trackingStates[messageId] = state
        timer.start()
    }

    private func confirmTracking(messageId: EngineMessage.Id) {
        guard var state = trackingStates[messageId], !state.confirmed else { return }
        let now = Date.timeIntervalSinceReferenceDate
        state.confirmed = true
        state.startTime = now
        state.lastTickTime = now
        state.startGraceTimer = nil
        trackingStates[messageId] = state
        scheduleFinalizeTimer()
    }

    private func startEndGrace(for messageId: EngineMessage.Id) {
        guard var state = trackingStates[messageId] else { return }
        if !state.confirmed {
            state.startGraceTimer?.invalidate()
            trackingStates.removeValue(forKey: messageId)
            scheduleFinalizeTimer()
            return
        }
        let timer = SwiftSignalKit.Timer(timeout: 0.3, repeat: false, completion: { [weak self] in
            self?.finalizeTracking(messageId: messageId)
        }, queue: .mainQueue())
        state.endGraceTimer = timer
        trackingStates[messageId] = state
        timer.start()
    }

    private func finalizeTracking(messageId: EngineMessage.Id) {
        guard var state = trackingStates[messageId] else { return }
        state.startGraceTimer?.invalidate()
        state.endGraceTimer?.invalidate()

        if state.confirmed {
            if !isGloballyPaused {
                accumulate(&state, until: Date.timeIntervalSinceReferenceDate)
            }

            if state.accumulatedTimeMs >= 300 {
                let heightToViewportRatio = state.viewportHeight > 0 ? Double(state.postHeight) / Double(state.viewportHeight) : 0
                let seenRangeRatio: Double
                if state.postHeight > 0 {
                    let seenHeight = state.seenRanges?.reduce(CGFloat.zero) { $0 + ($1.upperBound - $1.lowerBound) } ?? (state.seenBottom - state.seenTop)
                    seenRangeRatio = min(max(Double(seenHeight / state.postHeight), 0), 1)
                } else {
                    seenRangeRatio = 0
                }

                let metric = TelegramMessageReadMetric(
                    id: state.viewId,
                    messageId: state.messageId,
                    timeInViewMs: state.accumulatedTimeMs,
                    activeTimeInViewMs: state.accumulatedActiveTimeMs,
                    heightToViewportRatio: heightToViewportRatio,
                    seenRangeRatio: seenRangeRatio,
                    attribution: state.attribution,
                    surface: self.surface
                )
                pendingMetrics.append(metric)
                scheduleBatch()
            }
        }

        trackingStates.removeValue(forKey: messageId)
        scheduleFinalizeTimer()
    }

    private func finalizeExpired() {
        finalizeTimer = nil
        guard !isGloballyPaused else { return }
        let now = Date.timeIntervalSinceReferenceDate
        let expired = trackingStates.values.filter { $0.confirmed && now - $0.startTime >= trackingLimit }.map { $0.messageId }
        for id in expired {
            finalizeTracking(messageId: id)
        }
        scheduleFinalizeTimer()
    }

    private func scheduleFinalizeTimer() {
        finalizeTimer?.invalidate()
        finalizeTimer = nil
        guard !isGloballyPaused else { return }
        guard let deadline = trackingStates.values.filter({ $0.confirmed }).map({ $0.startTime + trackingLimit }).min() else { return }
        let timer = SwiftSignalKit.Timer(timeout: max(0, deadline - Date.timeIntervalSinceReferenceDate), repeat: false, completion: { [weak self] in
            self?.finalizeExpired()
        }, queue: .mainQueue())
        finalizeTimer = timer
        timer.start()
    }

    private func scheduleBatch() {
        guard batchTimer == nil else { return }
        let timer = SwiftSignalKit.Timer(timeout: 2.0, repeat: false, completion: { [weak self] in
            self?.flushBatch()
        }, queue: .mainQueue())
        batchTimer = timer
        timer.start()
    }

    private func flushBatch() {
        batchTimer?.invalidate()
        batchTimer = nil

        guard !pendingMetrics.isEmpty else { return }
        let metrics = pendingMetrics
        pendingMetrics.removeAll()

        _ = context.engine.messages.reportPeerReadMetrics(peerId: peerId, metrics: metrics).startStandalone()
    }
}
