import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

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
    enum Event { case changed, level(Float), failed(CallSessionError), moved(slug: String), closed }

    static let closingDelay = 1.6

    let id: CallSessionInternalId
    let peerId: PeerId
    let isOutgoing: Bool
    var invitation: (source: MessageId, others: [EnginePeer])?
    private(set) var isClosed = false
    private(set) var isMuted = false
    private var shown: CallState.State
    private let sessions: CallSessions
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

    init(_ id: CallSessionInternalId, with peerId: PeerId, isOutgoing: Bool, sessions: CallSessions, play: @escaping (CallTone?) -> Void,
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
                  participants: invitation?.others ?? [], conferenceReference: invitation?.source, supportsConferenceCalls: false)
    }

    var canCallAgain: Bool { if case let .terminated(_, reason, _) = shown { reason?.recall == true } else { false } }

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
        if isClosed { return }
        hangUpRequested = true
        sessions.drop(internalId: id, reason: .hangUp, debugLog: .single(nil))
        close()
    }

    func close() {
        guard !isClosed else { return }
        (isClosed, closing) = (true, nil)
        watching.dispose()
        stopEngine(nil)
        play(nil)
        report(self, .closed)
    }

    private func apply(_ next: CallSession) {
        guard !isClosed else { return }
        if case let .switchedToConference(slug) = next.state { return report(self, .moved(slug: slug)) }
        let previous = session?.state
        session = next
        let step = CallStep(from: previous, to: next.state, engine: context?.state, reception: reception, startedAt: startedAt ?? CFAbsoluteTimeGetCurrent(), hangUpRequested: hangUpRequested)
        switch step.state {
        case let .active(since, _, _), let .reconnecting(since, _, _): startedAt = since
        default: break
        }
        if step.losesConnection { sessions.drop(internalId: id, reason: .disconnect, debugLog: .single(nil)) }
        if let state = step.state { shown = state }
        switch step.engine {
        case .start: startEngine(next)
        case .stop: stopEngine(next.state)
        case .keep: break
        }
        guard !isClosed else { return }
        if step.becomesRemovable { closing = ClientTimer(Self.closingDelay, repeats: false) { [weak self] in self?.close() } }
        if step.state != nil {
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
        listening.add(combineLatest(queue: .mainQueue(), engine.state, engine.reception).start(next: { [weak self] state, reception in
            guard let self, state != context || reception != self.reception, let session = self.session else { return }
            (context, self.reception) = (state, reception)
            apply(session)
        }))
        listening.add((engine.audioLevel |> deliverOnMainQueue).start(next: { [weak self] in
            if let self, !isClosed { report(self, .level($0)) }
        }))
    }

    private func stopEngine(_ state: CallSessionState?) {
        guard let engine else { return }
        self.engine = nil
        listening.dispose()
        let ended: CallId? = if case let .terminated(id, _, _) = state { id } else { nil }
        engine.stop(callId: ended, debugLogValue: Promise())
        report(self, .level(0))
    }
}
