import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

protocol ClientCallSessions: AnyObject {
    func callState(internalId: CallSessionInternalId) -> Signal<CallSession, NoError>
    func accept(internalId: CallSessionInternalId)
    func drop(internalId: CallSessionInternalId, reason: DropCallReason, debugLog: Signal<String?, NoError>)
}

extension CallSessionManager: ClientCallSessions {}

protocol ClientCallEngine: AnyObject {
    var state: Signal<OngoingCallContextState?, NoError> { get }
    var reception: Signal<Int32?, NoError> { get }
    var audioLevel: Signal<Float, NoError> { get }
    func setIsMuted(_ value: Bool)
    func switchAudioInput(_ deviceId: String)
    func switchAudioOutput(_ deviceId: String)
    func stop(callId: CallId?, debugLogValue: Promise<String?>)
}

final class ClientCall {
    enum Event { case changed, level(Float), failed(CallSessionError), closed }

    static let closingDelay = 1.6

    let id: CallSessionInternalId
    let peerId: PeerId
    let isOutgoing: Bool
    private(set) var isClosed = false
    private(set) var isMuted = false
    private var shown: CallState.State
    private let sessions: ClientCallSessions
    private let makeEngine: (CallSession) -> ClientCallEngine?
    private let play: (CallTone?) -> Void
    private let report: (ClientCall, Event) -> Void
    private var session: CallSession?
    private var engine: ClientCallEngine?
    private var context: OngoingCallContextState?
    private var reception: Int32?
    private var startedAt: Double?
    private var hangUpRequested = false
    private var closing: ClientTimer?
    private let watching = MetaDisposable()
    private let listening = DisposableSet()

    init(_ id: CallSessionInternalId, with peerId: PeerId, isOutgoing: Bool, sessions: ClientCallSessions, play: @escaping (CallTone?) -> Void,
         engine: @escaping (CallSession) -> ClientCallEngine?, report: @escaping (ClientCall, Event) -> Void) {
        (self.id, self.peerId, self.isOutgoing, self.sessions, self.play, makeEngine, self.report) = (id, peerId, isOutgoing, sessions, play, engine, report)
        shown = isOutgoing ? .waiting : .ringing
    }

    deinit {
        watching.dispose()
        listening.dispose()
    }

    var state: CallState {
        CallState(state: shown, videoState: .notAvailable, remoteVideoState: .inactive, isMuted: isMuted, isOutgoingVideoPaused: true, remoteAspectRatio: 0,
                  remoteAudioState: context?.remoteAudioState ?? .active, remoteBatteryLevel: context?.remoteBatteryLevel ?? .normal, isScreenCapture: false,
                  participants: [], conferenceReference: nil, supportsConferenceCalls: false)
    }

    var canCallAgain: Bool {
        guard case let .terminated(_, reason, _) = shown else { return false }
        return reason?.recall == true
    }

    func start() {
        watching.set((sessions.callState(internalId: id) |> deliverOnMainQueue).start(next: { [weak self] in self?.apply($0) }))
    }

    func accept() { sessions.accept(internalId: id) }

    func toggleMute() {
        isMuted.toggle()
        engine?.setIsMuted(isMuted)
        report(self, .changed)
    }

    func use(_ devices: LoomAppDataCallDevices.Chosen) {
        engine?.switchAudioInput(devices.input)
        engine?.switchAudioOutput(devices.output)
    }

    func end() {
        guard !isClosed else { return }
        hangUpRequested = true
        sessions.drop(internalId: id, reason: .hangUp, debugLog: .single(nil))
        close()
    }

    private func close() {
        guard !isClosed else { return }
        (isClosed, closing) = (true, nil)
        watching.dispose()
        stopEngine(nil)
        play(nil)
        report(self, .closed)
    }

    private func apply(_ next: CallSession) {
        guard !isClosed else { return }
        let previous = session?.state
        session = next
        let step = CallStep(from: previous, to: next.state, engine: context?.state, reception: reception, startedAt: startedAt ?? CFAbsoluteTimeGetCurrent(), hangUpRequested: hangUpRequested)
        switch step.state {
        case let .active(since, _, _), let .reconnecting(since, _, _): startedAt = since
        default: break
        }
        if step.losesConnection { sessions.drop(internalId: id, reason: .disconnect, debugLog: .single(nil)) }
        var state = step.state, closes = step.becomesRemovable
        if case let .switchedToConference(slug) = next.state { (state, closes) = (.terminated(nil, .ended(.switchedToConference(slug: slug)), false), true) }
        if let state { shown = state }
        switch step.engine {
        case .start: startEngine(next)
        case .stop: stopEngine(next.state)
        case .keep: break
        }
        guard !isClosed else { return }
        if closes { closing = ClientTimer(Self.closingDelay, repeats: false) { [weak self] in self?.close() } }
        if state != nil {
            play(callTone(for: shown, isReconnecting: context?.state == .reconnecting, previous: previous, hasCallContext: context != nil, isOutgoing: isOutgoing))
            report(self, .changed)
        }
        if case .terminated = previous { return }
        if let error = callTerminationOutcome(next.state)?.error { report(self, .failed(error)) }
    }

    private func startEngine(_ session: CallSession) {
        guard let engine = makeEngine(session) else { return sessions.drop(internalId: id, reason: .disconnect, debugLog: .single(nil)) }
        self.engine = engine
        engine.setIsMuted(isMuted)
        listening.add((engine.state |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self, state != self.context, let session = self.session else { return }
            self.context = state
            self.apply(session)
        }))
        listening.add((engine.reception |> deliverOnMainQueue).start(next: { [weak self] reception in
            guard let self, reception != self.reception, let session = self.session else { return }
            self.reception = reception
            self.apply(session)
        }))
        listening.add((engine.audioLevel |> deliverOnMainQueue).start(next: { [weak self] in
            guard let self, !self.isClosed else { return }
            self.report(self, .level($0))
        }))
    }

    private func stopEngine(_ state: CallSessionState?) {
        guard let engine else { return }
        self.engine = nil
        listening.dispose()
        var ended: CallId?
        if case let .terminated(id, _, _) = state { ended = id }
        engine.stop(callId: ended, debugLogValue: Promise())
        report(self, .level(0))
    }
}
