import AppWiring
import CallsUI
import ChatCore
import HiddenChats
import InputDataUI
import LoomCore
import LoomNavigation
@_spi(LoomDesktop) @_spi(LoomTools) import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramApi
import TelegramCallsCore
import TelegramContext
@testable import TelegramCore
import TelegramEngineBackend
import TelegramScreenBackend
@testable import TelegramStart
import TelegramUtils
import XCTest

private final class CallStage: LoomWindowPresenter {
    let loading = ValuePromise(false), context: StartContext
    var opened: [LoomPresentedWindow] = []
    private(set) var shown: [LoomPresentedWindow] = []
    private(set) weak var raised: LoomPresentedWindow?
    private let calls: IncomingCalls

    init(_ shared: StartShared, _ account: Account) {
        StartTheme.install()
        let window = PortableWindow(size: TelegramStart.size), libraries = StartLibraries(shared, window: window), environment = LoomUIEnvironment { libraries.context() }
        InputDataUIHooks.install(mainWindow: { window }, loomEnvironment: { _ in environment })
        TelegramPeerAvatars.install()
        let context = StartContext(account, shared: shared, window: window, environment: environment), pages = LoomNavigationHost(LoomScreenHost(frame: .zero), window)
        context.bindings = AccountContextBindings(rootNavigation: { pages })
        installCalls()
        calls = IncomingCalls(shared) { [loading] _ in loading.get() }
        self.context = context
        LoomPresentedWindow.presenter = self
    }

    func present(_ window: LoomPresentedWindow) {
        if !opened.contains(where: { $0 === window }) { opened.append(window) }
        if !shown.contains(where: { $0 === window }) { shown.append(window) }
    }

    func withdraw(_ window: LoomPresentedWindow) { shown.removeAll { $0 === window } }
    func activate(_ window: LoomPresentedWindow) { raised = window }
    func place(_ window: LoomPresentedWindow, _ frame: CGRect) {}
    func setFullScreen(_ window: LoomPresentedWindow, _ full: Bool) {}
}

private final class SharedPhone: PlatformCaptureInput {
    let uniqueID = "desktop_capturer_window_0", localizedName = "Phone"
    let isConnected = true, isSuspended = false, capturesVideo = false, capturesMuxedMedia = true
}

private final class SharedWindow: PlatformScreenSharing {
    func sources() -> [PlatformShareSource] { [PlatformShareSource(id: "desktop_capturer_window_0", kind: .window, title: "Notes", pixelWidth: 640, pixelHeight: 480)] }
    func observeSources(_ handler: @escaping ([PlatformShareSource]) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func preview(of id: String, _ settings: PlatformSharePreviewSettings) -> PlatformSharePreview? { nil }
}

extension AccountMediaTests {
    private static let otherFriend = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_003))

    private func openStage() -> CallStage {
        (Platform.current.captureDevices as? HeadlessCaptureDevices)?.microphones = [HeadlessMicrophoneInput(uniqueID: "microphone")]
        return CallStage(Self.shared, Self.account)
    }

    private func finishEarlierSteps() { _ = Self.outcome(getPrivateCallSessionData(Self.account, sharedContext: Self.shared, peerId: Self.friend)) }

    private func ring(from peer: PeerId) throws -> CallSessionInternalId {
        let versions = Api.PhoneCallProtocol.phoneCallProtocol(.init(flags: 0, minLayer: 65, maxLayer: 92, libraryVersions: [CallSessionManagerImplementationVersion].supported.map(\.version)))
        var id: CallSessionInternalId?
        Self.account.callSessionManager.updateSession(.phoneCallRequested(.init(flags: 0, id: .random(in: 1 ... .max), accessHash: 1, date: 1_700_000_000, adminId: peer.id._internalGetInt64Value(),
                                                                                participantId: Self.account.peerId.id._internalGetInt64Value(), gAHash: Buffer(data: Data(count: 32)), protocol: versions))) { ringing in
            DispatchQueue.main.async { id = ringing?.1.id }
        }
        _ = Self.wait { id != nil }
        return try XCTUnwrap(id)
    }

    private func first<Value>(_ id: CallSessionInternalId, _ read: @escaping (CallSessionState) -> Value?) -> Value? {
        Self.outcome(Self.account.callSessionManager.callState(internalId: id) |> mapToSignal { read($0.state).map(Signal<Value, NoError>.single) ?? .complete() }).value
    }

    private func dropReason(_ id: CallSessionInternalId) -> CallSessionTerminationReason? {
        first(id) { state in
            guard case let .dropping(reason) = state else { return nil }
            return reason
        }
    }

    private func startsACall(_ start: () -> Disposable) throws -> PCallSession {
        let starting = start(), host = Self.shared!
        defer { starting.dispose() }
        XCTAssertTrue(settles { host.hasActiveCall })
        return try XCTUnwrap(host.getCrossAccountCallSession())
    }

    private func page(under view: LoomHostView) -> LoomView? { view as? LoomView ?? view.subviews.lazy.compactMap { self.page(under: $0) }.first }

    private func end(_ call: PCallSession) {
        call.setToRemovableState()
        call.hangUpCurrentCall()
    }

    func testCallsAskTheSameSystemProxyAsTheAccounts() throws {
        let shared: any SharedAccountContextProtocol = try XCTUnwrap(Self.shared)
        XCTAssertNotNil(shared.systemProxy)
    }

    func testAPageFindsThePictureOfAPersonItOnlyNames() {
        _ = openStage()
        let avatars = LoomPeerAvatars.make(account: Self.account), hidden = [Self.otherFriend]
        func update(_ change: @escaping (HiddenChatsSettings) -> HiddenChatsSettings) {
            _ = Self.outcome(HiddenChatsStorage.update(postbox: Self.account.postbox, userId: Self.account.peerId, change))
        }
        update { $0.adding(hidden) }
        var shown: Set<PeerId> = []
        let requests = [Self.otherFriend, Self.friend].map { id in
            avatars.loadImage(LoomPeerAvatars.name(id), size: CGSize(width: 40, height: 40), scale: 1) { image, _ in if image != nil { shown.insert(id) } }
        }
        defer { requests.forEach { $0?.cancel() } }
        XCTAssertTrue(Self.wait { !shown.isEmpty })
        XCTAssertEqual(shown, [Self.friend])
        update { $0.removing(hidden) }
        XCTAssertTrue(Self.wait { shown.count == 2 })
    }

    func testAnIncomingCallRingsInOneWindowIsAnsweredAndLeavesNothingAfterItsEnd() throws {
        let stage = openStage(), host = Self.shared!
        stage.loading.set(true)
        XCTAssertNotNil(CallsCoreHooks.shared.makeVideoSource(.never()))
        let id = try ring(from: Self.friend)
        finishEarlierSteps()
        XCTAssertFalse(host.hasActiveCall)
        stage.loading.set(false)
        XCTAssertTrue(settles { host.hasActiveCall })
        let call = try XCTUnwrap(host.getCrossAccountCallSession())
        XCTAssertEqual(call.internalId, id)
        XCTAssertFalse(call.isOutgoing)
        XCTAssertNotNil(host.peerCall)
        stage.loading.set(false)
        finishEarlierSteps()
        XCTAssertTrue(host.getCrossAccountCallSession() === call)
        XCTAssertEqual([stage.opened.count, stage.shown.count], [1, 1])
        call.acceptCallSession()
        XCTAssertEqual(first(id) { state -> Bool? in
            if case .accepting = state { return true }
            return nil
        }, true)
        end(call)
        XCTAssertFalse(host.hasActiveCall)
        XCTAssertTrue(settles { stage.shown.isEmpty && host.peerCall == nil })
        XCTAssertEqual(dropReason(id), .ended(.hungUp))
    }

    func testWithoutAMicrophoneACallIsNeitherStartedNorAnswered() throws {
        let stage = openStage(), host = Self.shared!
        let devices = try XCTUnwrap(Platform.current.captureDevices as? HeadlessCaptureDevices)
        finishEarlierSteps()
        devices.microphones = []
        let starting = ChatNavigationHooks.startPhoneCall(stage.context, Self.friend, false)
        defer { starting.dispose() }
        finishEarlierSteps()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 3))
        XCTAssertFalse(host.hasActiveCall)
        let id = try ring(from: Self.friend)
        XCTAssertTrue(settles { host.hasActiveCall })
        let call = try XCTUnwrap(host.getCrossAccountCallSession())
        defer { end(call) }
        call.acceptCallSession()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 3))
        XCTAssertEqual(first(id) { state -> Bool? in
            if case .ringing = state { return true }
            return false
        }, true)
    }

    func testTheWindowOfACallIsNamedMovesAndFollowsThePointer() throws {
        let stage = openStage(), call = try startsACall { ChatNavigationHooks.startPhoneCall(stage.context, Self.friend, false) }
        defer { end(call) }
        let window = try XCTUnwrap(stage.shown.first as? PortableWindow), page = try XCTUnwrap(self.page(under: window.root))
        XCTAssertEqual(window.title, "Alice Cooper")
        XCTAssertTrue(settles { sequence(first: page, next: \.superview).allSatisfy { $0.shownOpacity == 1 } })
        XCTAssertEqual(page.runtime.value(of: "animating"), true)
        func follows(_ kind: PlatformEventKind, _ isInside: Bool, line: UInt = #line) {
            window.sendEvent(DesktopInputEvent(typeMask: DesktopInputEvent.mask(for: kind), kind: kind, hostWindow: window, location: CGPoint(x: 20, y: 20)))
            XCTAssertTrue(settles {
                guard case let .record(data)? = page.runtime.value(of: "data") else { return false }
                return data["mouseInside"] == .bool(isInside)
            }, line: line)
        }
        follows(.mouseExited, false)
        follows(.mouseMoved, true)
        follows(.mouseExited, false)
        follows(.mouseEntered, true)
        let usual = Platform.current, windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        windows.update(window) { $0.isOrderedIn = true }
        follows(.mouseMoved, false)
        windows.bringToFront(window, frame: window.frame)
        follows(.mouseMoved, true)
        windows.bringForeignToFront(frame: window.frame)
        follows(.mouseMoved, false)
        Platform.install(usual)
        window.close()
        XCTAssertTrue(settles { page.runtime.value(of: "animating") == false && stage.shown.isEmpty })
        XCTAssertTrue(Self.shared.getCrossAccountCallSession() === call)
        showCallWindow(call)
        XCTAssertTrue(settles { page.runtime.value(of: "animating") == true && stage.shown.first === window })
    }

    func testTheScreenButtonOfACallOpensOneWindowThatFollowsTheCall() throws {
        let stage = openStage(), call = try startsACall { ChatNavigationHooks.startPhoneCall(stage.context, Self.friend, false) }, usual = Platform.current
        Platform.install(Platform.headless(screenSharing: SharedWindow()))
        defer { Platform.install(usual) }
        XCTAssertTrue(settles { stage.shown.count == 1 })
        weak var picker: LoomPresentedWindow?
        func press(_ leave: () -> Void) {
            call.toggleScreenCapture()
            XCTAssertEqual(stage.shown.count, 2)
            picker = stage.shown.last
            leave()
            stage.opened = []
            XCTAssertTrue(settles { picker == nil })
        }
        press {
            showCallWindow(call)
            XCTAssertFalse(stage.raised === picker)
            call.toggleScreenCapture()
            XCTAssertTrue(stage.shown.count == 2 && stage.raised === picker)
            call.mute()
            XCTAssertEqual(picker.flatMap { page(under: $0.root) }?.runtime.value(of: "muted"), true)
            XCTAssertTrue(settles { picker.flatMap { page(under: $0.root) }?.handle("button", ["share"]) == true && stage.shown.count == 1 })
            XCTAssertTrue(call.isScreenCapture)
            call.toggleScreenCapture()
            XCTAssertFalse(call.isScreenCapture)
        }
        press {
            final class Covered: LoomWindowSystem {
                func isOccluded(_ window: LoomViewWindow) -> Bool? { true }
                func visibleScreenFrame(of window: LoomViewWindow) -> CGRect? { nil }
                func setCaptureExclusion(_ rect: CGRect?, of window: LoomViewWindow) -> Bool { false }
                func isFullScreen(_ window: LoomViewWindow) -> Bool? { nil }
                func titleChanged(of window: LoomViewWindow) {}
                func hasSheetOrMenu(_ window: LoomViewWindow) -> Bool { false }
            }
            guard let window = picker as? PortableWindow else { return XCTFail("Missing picker window") }
            let cover = Covered()
            var exposed: [Bool] = []
            let watch = window.exposure.start(next: { exposed.append($0) })
            window.system = cover
            window.system = nil
            window.isMiniaturized = true
            window.isMiniaturized = false
            stage.withdraw(window)
            window.closedBySystem()
            watch.dispose()
            XCTAssertEqual(exposed, [true, false, true, false, true, false])
        }
        press { picker?.close() }
        press { end(call) }
        XCTAssertTrue(settles { stage.shown.isEmpty })
    }

    func testTheMicrophoneTurnedOffAfterShareStaysOffWhenTheScreenStarts() throws {
        let stage = openStage(), call = try startsACall { ChatNavigationHooks.startPhoneCall(stage.context, Self.friend, false) }, usual = Platform.current
        let devices = try XCTUnwrap(usual.captureDevices as? HeadlessCaptureDevices)
        Platform.install(Platform.headless(capturePermissions: HeadlessCapturePermissions(statuses: [.video: .granted]), captureDevices: devices))
        devices.cameras = [SharedPhone()]
        devices.makeDefault("")
        var states: [CallState] = []
        let watching = call.state.start(next: { states.append($0) })
        defer {
            watching.dispose()
            end(call)
            devices.cameras = []
            devices.makeDefault("")
            Platform.install(usual)
        }
        XCTAssertTrue(settles { stage.shown.count == 1 })
        for turnsOffLater in [false, true] {
            call.mute()
            call.toggleScreenCapture()
            let page = try XCTUnwrap(stage.shown.last.flatMap { self.page(under: $0.root) })
            XCTAssertTrue(settles { page.element(withId: "microphone").map { page.tap($0) } != nil })
            XCTAssertTrue(settles { page.handle("button", ["share"]) && stage.shown.count == 1 })
            states = []
            if turnsOffLater { call.mute() }
            XCTAssertTrue(settles { states.contains(where: \.isScreenCapture) })
            XCTAssertEqual(states.last?.isMuted, turnsOffLater)
            call.disableScreenCapture()
        }
    }

    func testTheCallButtonOfAChatStartsACallAndASecondCallIsMissed() throws {
        let stage = openStage()
        let call = try startsACall { ChatNavigationHooks.startPhoneCall(stage.context, Self.friend, false) }
        XCTAssertTrue(call.isOutgoing)
        XCTAssertEqual(call.peerId, Self.friend)
        XCTAssertTrue(settles { stage.shown.count == 1 })
        XCTAssertEqual(dropReason(try ring(from: Self.otherFriend)), .ended(.missed))
        XCTAssertTrue(Self.shared.getCrossAccountCallSession() === call)
        XCTAssertEqual([stage.opened.count, stage.shown.count], [1, 1])
        end(call)
        XCTAssertFalse(Self.shared.hasActiveCall)
        XCTAssertTrue(settles { stage.shown.isEmpty && Self.shared.peerCall == nil })
    }

    func testACallFromAHiddenChatIsBusyAndOpensNothing() throws {
        let stage = openStage(), postbox = Self.account.postbox, userId = Self.account.peerId, chats = HiddenChatsContext.context(for: Self.account)
        _ = Self.outcome(HiddenChatsStorage.update(postbox: postbox, userId: userId) { $0.adding([Self.friend]) })
        defer {
            _ = Self.outcome(HiddenChatsStorage.update(postbox: postbox, userId: userId) { $0.removing([Self.friend]) })
            _ = Self.wait { chats.current.allowsActivity(from: Self.friend) }
        }
        XCTAssertTrue(Self.wait { !chats.current.allowsActivity(from: Self.friend) })
        XCTAssertEqual(dropReason(try ring(from: Self.friend)), .ended(.busy))
        XCTAssertFalse(Self.shared.hasActiveCall)
        XCTAssertTrue(stage.opened.isEmpty)
    }

    func testTheCallsTabListsAStoredCallAndCallsBack() throws {
        let stage = openStage(), id = MessageId(peerId: Self.friend, namespace: Namespaces.Message.Cloud, id: 9_000), tags: GlobalMessageTags = [.Calls, .MissedCalls]
        let missed = TelegramMediaAction(action: .phoneCall(callId: 1, discardReason: .missed, duration: nil, isVideo: false))
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_700_000_000, flags: [.Incoming], tags: [], globalTags: tags, localTags: [], forwardInfo: nil,
                                   authorId: Self.friend, text: "", attributes: [], media: [missed])
        _ = Self.outcome(Self.account.postbox.transaction { $0.replaceGlobalMessageTagsHole(globalTags: tags, index: .absoluteUpperBound(), with: nil, messages: [message]) })
        defer { _ = Self.outcome(Self.account.postbox.transaction { $0.deleteMessages([id], forEachMedia: nil) }) }
        let page = try XCTUnwrap(LoomScreens.controller("calls.recent", context: stage.context) as? LoomScreenController)
        page.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 600))
        var title: Value?
        XCTAssertTrue(Self.wait {
            guard case let .record(data)? = page.loomView?.runtime.value(of: "data"), case let .record(call)? = data["calls"]?.asList?.first else { return false }
            title = call["title"]
            return true
        })
        XCTAssertEqual(title, "Alice Cooper")
        let row = "\(Self.friend.toInt64())_\(id.namespace)_\(id.id)", call = try startsACall {
            page.handle("open", [.string(row)])
            return EmptyDisposable
        }
        XCTAssertEqual(call.peerId, Self.friend)
        end(call)
    }
}
