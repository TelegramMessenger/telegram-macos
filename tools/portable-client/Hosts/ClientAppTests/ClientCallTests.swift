@testable import ClientApp
#if CLIENT_CALLS
import CallEngine
#endif
import ClientTestSupport
import Foundation
import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

private final class FakeSessions: CallSessions {
    let id = CallSessionInternalId()
    private let states = ValuePipe<CallSession>()
    private(set) var log: [String] = []
    var isOutgoing = false

    func callState(internalId: CallSessionInternalId) -> Signal<CallSession, NoError> { states.signal() }
    func accept(internalId: CallSessionInternalId) { log.append("accept") }
    func drop(internalId: CallSessionInternalId, reason: DropCallReason, debugLog: Signal<String?, NoError>) { log.append("drop \(reason)") }

    func send(_ state: CallSessionState) {
        states.putNext(CallSession(id: id, stableId: 1, isOutgoing: isOutgoing, type: .audio, state: state, isVideoPossible: false))
    }
}

private final class FakeEngine: ClientCallEngine {
    let states = ValuePromise<OngoingCallContextState?>(nil), bars = ValuePromise<Int32?>(4), levels = ValuePromise<Float>(0)
    private(set) var log: [String] = []

    var state: Signal<OngoingCallContextState?, NoError> { states.get() }
    var reception: Signal<Int32?, NoError> { bars.get() }
    var audioLevel: Signal<Float, NoError> { levels.get() }
    func switchAudioInput(_ deviceId: String) { log.append("use \(deviceId)") }
    func switchAudioOutput(_ deviceId: String) {}
    func setIsMuted(_ value: Bool) { log.append(value ? "mute" : "unmute") }
    func stop(callId: CallId?, debugLogValue: Promise<String?>) { log.append("stop \(callId.map { String($0.id) } ?? "")") }

    func send(_ state: OngoingCallContextState.State, muted: Bool = false) {
        states.set(OngoingCallContextState(state: state, videoState: .inactive, remoteVideoState: .inactive, remoteAudioState: muted ? .muted : .active, remoteBatteryLevel: .normal, remoteAspectRatio: 0))
    }
}

final class ClientCallTests: XCTestCase {
    private let sessions = FakeSessions(), engine = FakeEngine()
    private var made = 0, tones: [CallTone?] = [], events: [String] = []

    private var active: CallSessionState {
        let connection = CallSessionConnection.reflector(.init(id: 1, ip: "192.0.2.1", ipv6: "", isTcp: false, port: 443, peerTag: Data()))
        return .active(id: CallId(id: 7, accessHash: 2), key: Data(count: 256), keyVisualHash: Data((0 ..< 32).map { UInt8($0) }), connections: .init(primary: connection, alternatives: []), maxLayer: 92, version: "13.0.0",
                       customParameters: nil, allowsP2P: true, supportsConferenceCalls: false)
    }

    private func ended(_ reason: CallSessionTerminationReason) -> CallSessionState { .terminated(id: CallId(id: 7, accessHash: 2), reason: reason, options: []) }

    private func call(isOutgoing: Bool = false, engine: ClientCallEngine? = nil) -> ClientCall {
        sessions.isOutgoing = isOutgoing
        let call = ClientCall(sessions.id, with: SamplePeers.id(2), isOutgoing: isOutgoing, sessions: sessions, play: { [unowned self] in tones.append($0) }, engine: { [unowned self] _ in
            made += 1
            return engine ?? self.engine
        }) { [unowned self] _, event in
            switch event {
            case let .failed(error): events.append("failed \(error)")
            case let .moved(slug): events.append("moved \(slug)")
            case .closed: events.append("closed")
            case .changed, .level: break
            }
        }
        call.start()
        return call
    }

    private func phase(_ call: ClientCall) -> String { callBarFacts(call.state, title: nil, accountName: nil, accountUsername: nil, accountCount: 1)["phase"]?.asString ?? "" }

    func testAnAcceptedCallConnectsMutesSurvivesALossAndHangsUp() {
        let call = call()
        XCTAssertEqual(phase(call), "ringing")
        sessions.send(.ringing)
        XCTAssertEqual(tones, [.ringing])
        call.accept()
        sessions.send(.accepting)
        sessions.send(active)
        XCTAssertEqual(phase(call), "connecting")
        engine.send(.connected)
        XCTAssertEqual(phase(call), "active")
        XCTAssertEqual(tones.last, .some(nil))
        call.toggleMute()
        engine.send(.reconnecting, muted: true)
        XCTAssertEqual([phase(call), call.state.remoteAudioState == .muted ? "muted" : ""], ["reconnecting", "muted"])
        XCTAssertEqual(tones.last, .connecting)
        engine.send(.connected)
        XCTAssertEqual(phase(call), "active")
        call.end()
        call.end()
        sessions.send(ended(.ended(.hungUp)))
        XCTAssertEqual(sessions.log, ["accept", "drop hangUp"])
        XCTAssertEqual(engine.log, ["unmute", "mute", "stop "])
        XCTAssertEqual([made, events.count], [1, 1])
        XCTAssertEqual(tones.last, .some(nil))
    }

    func testDecliningNeverMakesAnEngine() {
        let call = call()
        sessions.send(.ringing)
        call.end()
        XCTAssertEqual(sessions.log, ["drop hangUp"])
        XCTAssertEqual([made, events.count], [0, 1])
    }

    func testTheOtherSideHangingUpClosesTheCallAfterAMoment() {
        let call = call(isOutgoing: true)
        sessions.send(.requesting(ringing: true))
        XCTAssertEqual(tones, [.ringback])
        sessions.send(active)
        engine.send(.connected)
        sessions.send(ended(.ended(.hungUp)))
        XCTAssertEqual(engine.log, ["unmute", "stop 7"])
        XCTAssertEqual([phase(call), tones.last == .some(.ended) ? "tone" : ""], ["terminated", "tone"])
        XCTAssertFalse(call.isClosed)
        let closed = expectation(description: "closed")
        DispatchQueue.main.asyncAfter(deadline: .now() + ClientCall.closingDelay + 0.3) { closed.fulfill() }
        wait(for: [closed], timeout: 5)
        XCTAssertTrue(call.isClosed)
    }

    func testABusyCallStaysAndCanBeRepeated() {
        let call = call(isOutgoing: true)
        sessions.send(.requesting(ringing: true))
        sessions.send(ended(.ended(.busy)))
        XCTAssertEqual(tones, [.ringback, .busy])
        XCTAssertTrue(call.canCallAgain)
        XCTAssertFalse(call.isClosed)
    }

    func testHangingUpWhileConnectingStopsTheEngine() {
        let call = call()
        sessions.send(.accepting)
        sessions.send(active)
        engine.send(.initializing)
        call.end()
        XCTAssertEqual(engine.log, ["unmute", "stop "])
        XCTAssertEqual(events, ["closed"])
    }

    func testALostCallIsDroppedAndToldApart() {
        let call = call()
        sessions.send(active)
        engine.send(.connected)
        engine.send(.failed)
        XCTAssertEqual(sessions.log, ["drop disconnect"])
        sessions.send(ended(.error(.disconnected)))
        sessions.send(ended(.error(.disconnected)))
        XCTAssertEqual(events, ["failed disconnected"])
        XCTAssertTrue(call.canCallAgain)
    }

    func testACallThatBecomesAConferenceMovesWithoutHangingUp() {
        let call = call()
        sessions.send(active)
        engine.send(.connected)
        sessions.send(.switchedToConference(slug: "room"))
        XCTAssertEqual(events, ["moved room"])
        call.close()
        XCTAssertEqual(sessions.log, [])
        XCTAssertEqual(engine.log, ["unmute", "stop "])
    }

    func testAnInvitationShowsTheConferenceAndAnsweringItNeverDeclinesIt() throws {
        let sample = try SampleApp(self, opensSettings: false), calls = try XCTUnwrap(sample.app.main?.calls)
        let source = MessageId(peerId: SamplePeers.id(2), namespace: Namespaces.Message.Cloud, id: 77), invited = ConferenceInvitation(sessions, .single(.ringing))
        calls.begin(sessions.id, with: SamplePeers.id(2), isOutgoing: false, invitation: (source, []), sessions: invited)
        try sample.settle("a ringing conference") { sample.shows("action_accept") && sample.texts().contains("Group Call") }
        try sample.tap("action_accept")
        try sample.settle("the call gave way") { calls.call == nil }
        XCTAssertEqual(sessions.log, [])
        XCTAssertEqual(made, 0)
    }

    func testOnlyPeopleWhoTakeCallsCanBeCalled() throws {
        let sample = try SampleApp(self, opensSettings: false), versions = [CallSessionManagerImplementationVersion(version: "13.0.0", supportsVideo: false)]
        func canCall(_ id: PeerId, _ versions: [CallSessionManagerImplementationVersion]) throws -> Bool {
            let view = try XCTUnwrap(first(sample.account.postbox.peerView(id: id)) { peerViewMainPeer($0) != nil })
            return ClientCalls.canCall(view, from: sample.account.peerId, versions: versions)
        }
        try sample.settle("the chats") { !sample.chats.isEmpty }
        let person = try XCTUnwrap(sample.chats.first { $0.namespace == Namespaces.Peer.CloudUser }), group = try XCTUnwrap(sample.chats.first { $0.namespace != Namespaces.Peer.CloudUser })
        XCTAssertTrue(try canCall(person, versions))
        XCTAssertFalse(try canCall(person, []))
        XCTAssertFalse(try canCall(group, versions))
        XCTAssertFalse(try canCall(sample.account.peerId, versions))
    }

    func testTheGearOpensTheAppsSettingsAndAChosenDeviceReachesTheEngine() throws {
        try XCTSkipIf(ClientCallEngines.versions.isEmpty)
        let devices = HeadlessCaptureDevices(microphones: [HeadlessMicrophoneInput(uniqueID: "Built-in"), HeadlessMicrophoneInput(uniqueID: "Headset")])
        Platform.install(Platform.headless(captureDevices: devices))
        defer { Platform.install(Platform.headless()) }
        let sample = try SampleApp(self, opensSettings: false), calls = try XCTUnwrap(sample.app.main?.calls)
        calls.makeEngine = { [engine] _, _, _, chosen in
            engine.switchAudioInput(chosen.input)
            return engine
        }
        calls.begin(sessions.id, with: SamplePeers.id(2), isOutgoing: true, sessions: sessions)
        sessions.send(active)
        engine.send(.connected)
        try sample.settle("the gear") { sample.shows("settings") && engine.log.last == "use Built-in" }
        try sample.tap("settings")
        try sample.settle("the settings") { sample.shows("input") && sample.texts().contains("Built-in") == false && devices.opened.last?.uniqueID == "Built-in" }
        XCTAssertTrue(sample.app.appearance.isDark)
        try sample.tap("input")
        try sample.settle("the microphones") { sample.shows("Headset") }
        try sample.tap("Headset")
        try sample.settle("the headset") { engine.log.last == "use Headset" && devices.opened.last?.uniqueID == "Headset" }
        devices.unplug("Headset")
        try sample.settle("the built-in microphone again") { engine.log.last == "use Built-in" }
        sample.app.sheet.close()
        XCTAssertFalse(sample.app.appearance.isDark)
        try sample.settle("a closed microphone") { devices.opened.allSatisfy(\.isStopped) }
        calls.call?.end()
    }

    func testTheWindowShowsTheAppsOwnCallScreenAndBar() throws {
        let sample = try SampleApp(self, opensSettings: false), calls = try XCTUnwrap(sample.app.main?.calls)
        calls.makeEngine = { [engine] _, _, _, _ in engine }
        sample.app.main?.open(SamplePeers.id(2))
        calls.begin(sessions.id, with: SamplePeers.id(2), isOutgoing: false, sessions: sessions)
        sessions.send(.ringing)
        try sample.settle("the chat") { sample.app.window?.value("chat").fields?["title"]?.asString?.isEmpty == false }
        let name = try XCTUnwrap(sample.app.window?.value("chat").fields?["title"]?.asString)
        func hasTimer() -> Bool { sample.texts().contains { $0.hasPrefix("00:0") } }
        try sample.settle("a ringing call") { sample.shows("action_accept") && sample.shows("action_end") && sample.shows("Accept") }
        try sample.tap("action_accept")
        XCTAssertEqual(sessions.log, ["accept"])
        sessions.send(active)
        engine.send(.connected)
        try sample.settle("the timer") { hasTimer() && !sample.shows("action_accept") }
        XCTAssertTrue(sample.texts().contains(name))
        try sample.tap("action_mute")
        XCTAssertEqual(engine.log, ["unmute", "mute"])
        try sample.tap("call-hide")
        try sample.settle("the bar") { sample.shows("leave") && !sample.shows("action_end") && hasTimer() }
        try sample.tap("mute")
        XCTAssertEqual(engine.log, ["unmute", "mute", "unmute"])
        try sample.tap("status")
        try sample.settle("the call again") { sample.shows("action_end") }
        try sample.tap("call-hide")
        try sample.tap("leave")
        XCTAssertEqual(sessions.log, ["accept", "drop hangUp"])
        XCTAssertNil(calls.call)
        sample.draw(2)
        XCTAssertFalse(sample.shows("callbar"))
    }

    func testAGroupCallUsesTheAppsOwnScreenAndBar() throws {
        try XCTSkipIf(ClientCallEngines.versions.isEmpty)
        let sample = try SampleApp(self, opensSettings: false), calls = try XCTUnwrap(sample.app.main?.calls), club = ClientSampleChannels.club.id
        func call(_ active: CachedChannelData.ActiveCall?) {
            _ = awaited(sample.account.postbox.transaction { $0.updatePeerCachedData(peerIds: [club]) { ($1 as? CachedChannelData)?.withUpdatedActiveCall(active) ?? $1 } })
        }
        call(.init(id: 5, accessHash: 6, title: nil, scheduleTimestamp: nil, subscribedToScheduled: false, isStream: false))
        sample.app.main?.open(club)
        try sample.settle("the call button") { sample.app.window?.value("chat").fields?["callable"]?.isTruthy == true }
        calls.place(club)
        try sample.settle("the room") { calls.room?.surface?.value("call").fields?["participants"]?.asList?.count == 1 }
        let room = try XCTUnwrap(calls.room), facts = try XCTUnwrap(room.surface?.value("call").fields)
        XCTAssertEqual([facts["networkState"], facts["isMuted"], facts["hasChat"], facts["isConference"], facts["captionStatus"]], ["connecting", true, true, false, "unavailable"])
        XCTAssertEqual(facts["width"]?.asDouble, Double(sample.size.width))
        try sample.settle("the group's name") { sample.texts(in: room.surface!).contains(ClientSampleChannels.club.title) }
        try sample.tap("call-hide")
        try sample.settle("the bar") { sample.app.window?.value("call").fields?["open"] == false && sample.shows("callbar") && sample.app.screens["callbar"] === room.bar }
        XCTAssertFalse(sample.app.appearance.isInRoom)
        calls.place(club)
        try sample.settle("the same room again") { sample.app.window?.value("call").fields?["open"]?.isTruthy == true && calls.room === room }
        try checkTheRoom(XCTUnwrap(room as? GroupCallRoom), sample)
        room.end()
        try sample.settle("the end") { calls.room == nil && sample.app.screens["call"] == nil }
        call(nil)
        try sample.settle("no call button") { sample.app.window?.value("chat").fields?["callable"]?.isTruthy != true }
    }

    private func checkTheRoom(_ room: GroupCallRoom, _ sample: SampleApp) throws {
        #if CLIENT_CALLS
        let room = try XCTUnwrap(room as? ClientGroupCall)
        func request(_ modes: [Value]) -> Value { ["peerId": "42", "endpoint": "camera", "modes": .list(modes), "minimum": "thumbnail", "maximum": "medium"] }
        let frames = ValuePipe<CallPicture>()
        var opened: [String] = []
        room.pictures = { opened.append("\($0) \($1)"); return frames.signal() }
        room.publish(["requestVideo", [request(["main", "list"])]])
        let video = try XCTUnwrap(room.picture("gcVideo:main:camera") as? ClientRoomVideo)
        XCTAssertTrue(room.picture("gcVideo:list:camera") === video)
        XCTAssertNil(room.picture("gcVideo:main:other"))
        XCTAssertEqual(opened, ["camera false"])
        frames.putNext(CallPicture(pixels: .planes(.init(width: 4, height: 2, y: Data(count: 8), strideY: 4, u: Data(count: 2), strideU: 2, v: Data(count: 2), strideV: 2))))
        XCTAssertTrue(video.surface.draw(Canvas(), CGRect(x: 0, y: 0, width: 8, height: 8), Radii(), .fit))
        room.publish(["requestVideo", []])
        XCTAssertNil(room.picture("gcVideo:main:camera"))

        var captured: [String] = []
        room.capture = { captured.append("\($0) \($1)") }
        room.publish(["shareVideo", false])
        XCTAssertEqual(captured, [])
        try sample.settle("no camera") { sample.shows("toast") }
        room.publish(["shareScreencast", true])
        XCTAssertEqual(captured, ["desktop_capturer_pipewire true"])

        room.publish(["inviteMembers"])
        try sample.settle("the people to invite") { sample.app.window?.value("modal") != .null }
        sample.app.main?.pages.closeModals()
        #endif
    }
}
