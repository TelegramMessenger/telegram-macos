import Foundation
import InputDataUI
import XCTest
import TelegramCallsCore
import TelegramCore
import Localization
import LoomCore
@_spi(LoomTools) import LoomUI
#if !canImport(AppKit)
import LoomSignalBridge
import PlatformServices
#endif
@testable import CallVideoLayer
@testable import CallsUI

#if canImport(AppKit)
typealias CallTestWindow = NSWindow
typealias CallTestView = NSView
#else
typealias CallTestWindow = PortableWindow
typealias CallTestView = LoomHostView
#endif

func hostCall(_ view: CallTestView?, size: CGSize) -> CallTestWindow {
    #if canImport(AppKit)
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = view
    #else
    let window = PortableWindow(size: size)
    view.map { window.root.addSubview($0) }
    #endif
    return window
}

func callTextSize(_ text: String) -> CGSize {
    #if canImport(AppKit)
    return LoomTextMetrics.hostSize(text, font: .init(size: 13, weight: "medium"))
    #else
    return CGSize(width: text.count * 7, height: 16)
    #endif
}

class PeerCallTestCase: XCTestCase {
    let environment = LoomUIEnvironment {
        var context = LoomUIContext(theme: .light, localize: _NSLocalizedString)
        context.format = { Value.localized($0, $1) }
        return context
    }

    override class func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }
}

enum TestStrings {
    static let loaded: Bool = {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = root.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings")
        guard let dict = NSDictionary(contentsOf: url) as? [String: String] else {
            return false
        }
        let entries = dict.map { LocalizationEntry.string(key: $0.key, value: $0.value) }
        let localization = TelegramCore.Localization(version: 0, entries: entries)
        let component = LocalizationComponent(languageCode: "en", localizedName: "English", localization: localization, customPluralizationCode: nil)
        applyUILocalization(LocalizationSettings(primaryComponent: component, secondaryComponent: nil))
        return true
    }()
}

func makeUser(id: Int64 = 1, firstName: String?, lastName: String? = nil, username: String? = nil) -> EnginePeer {
    return .user(TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: firstName, lastName: lastName, username: username, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
}

func makeCall(
    _ state: CallState.State,
    videoState: CallState.VideoState = .notAvailable,
    remoteVideoState: CallState.RemoteVideoState = .inactive,
    isMuted: Bool = false,
    isOutgoingVideoPaused: Bool = false,
    remoteAudioState: CallState.RemoteAudioState = .active,
    remoteBatteryLevel: CallState.RemoteBatteryLevel = .normal,
    isScreenCapture: Bool = false,
    participants: [EnginePeer] = [],
    conferenceReference: EngineMessage.Id? = nil,
    supportsConferenceCalls: Bool = true
) -> CallState {
    CallState(state: state, videoState: videoState, remoteVideoState: remoteVideoState, isMuted: isMuted, isOutgoingVideoPaused: isOutgoingVideoPaused, remoteAspectRatio: 1.0, remoteAudioState: remoteAudioState, remoteBatteryLevel: remoteBatteryLevel, isScreenCapture: isScreenCapture, participants: participants, conferenceReference: conferenceReference, supportsConferenceCalls: supportsConferenceCalls)
}

func makeState(_ call: CallState, peer: EnginePeer? = nil, accountPeer: EnginePeer? = nil, known: Bool = true, canBeRemoved: Bool = false, emoji: String? = nil) -> PeerCallState {
    PeerCallState(peer: peer, accountPeer: accountPeer, call: known ? call : nil, canBeRemoved: canBeRemoved, supportsConference: true, mouseInside: true, keyEmoji: emoji)
}

extension CallState {
    func withRemoteVideoActive() -> CallState {
        CallState(state: state, videoState: videoState, remoteVideoState: .active, isMuted: isMuted, isOutgoingVideoPaused: isOutgoingVideoPaused, remoteAspectRatio: remoteAspectRatio, remoteAudioState: remoteAudioState, remoteBatteryLevel: remoteBatteryLevel, isScreenCapture: isScreenCapture, participants: participants, conferenceReference: conferenceReference, supportsConferenceCalls: supportsConferenceCalls)
    }
}

let legacyCallColorSets = [
    ["#568FD6", "#626ED5", "#A667D5", "#7664DA"],
    ["#ACBD65", "#459F8D", "#53A4D1", "#3E917A"],
    ["#C0508D", "#F09536", "#CE5081", "#FC7C4C"],
    ["#18222C", "#1D2935", "#22303E", "#263646"],
]

func legacyCallColors(_ stateIndex: Int) -> [String] {
    legacyCallColorSets[max(0, min(legacyCallColorSets.count - 1, stateIndex))]
}

func startedSecondsAgo(_ seconds: Double) -> Double {
    return CFAbsoluteTimeGetCurrent() - seconds
}

let conferenceMessageId = EngineMessage.Id(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(9)), namespace: Namespaces.Message.Cloud, id: 42)

extension PeerCallSurface {
    var pageView: (any LoomPageView)? { controller.platformView }
    var frame: NSRect {
        get { view.frame }
        set {
            view.frame.origin = newValue.origin
            resize(to: newValue.size)
        }
    }
    var bounds: NSRect { frame.size.bounds }

    func update(_ state: PeerCallState, actions: ((PeerCallCommand) -> Void)? = nil, faded: Bool = false, duration: Double = 0, videos: [PeerCallMedia.Video] = []) {
        var state = state
        var videos = videos
        if faded {
            state.mouseInside = false
            state.call = state.call?.withRemoteVideoActive()
            let view = CallVideoPictures(frames: .never())
            view.videoMetrics = .init(resolution: CGSize(width: 1280, height: 720), rotationAngle: 0, followsDeviceOrientation: false, sourceId: 0)
            videos = [.init(view: view, isIncoming: true)]
        }
        media.perform = actions
        media.update(state, size: frame.size, animated: duration > 0, videos: videos)
    }

    var keyShown: Bool { pageView?.value(of: "keyShown")?.isTruthy == true }

    func callTarget(at point: NSPoint) -> AnyObject? {
        let location = view.superview.map { view.convert(point, to: $0) } ?? point
        guard let hit = view.hitTest(location) else { return nil }
        if let page = pageView, hit === page, page.interactiveRegion(at: page.convert(point, from: view)) == nil {
            return self
        }
        return hit
    }

    var subviews: [CallTestView] {
        #if canImport(AppKit)
        guard view.window?.contentView === view else { return [] }
        #else
        guard view.window != nil else { return [] }
        #endif
        return [view]
    }
}

extension LoomPageView {
    func row(_ id: String) -> [String: Any]? { inspectionRows().first { $0["id"] as? String == id } }
    func rowText(_ id: String) -> String? { row(id)?["text"] as? String }
    func rowLabel(_ id: String) -> String? { row(id)?["label"] as? String }
    func rowStyle(_ id: String) -> [String: Any]? { row(id)?["style"] as? [String: Any] }
    func rowColor(_ id: String, key: String = "foreground") -> String? {
        guard let raw = rowStyle(id)?[key] as? String else { return nil }
        return raw.count == 9 && raw.hasSuffix("FF") ? String(raw.prefix(7)) : raw
    }
    func click(at point: CGPoint) throws {
        #if canImport(AppKit)
        let location = convert(point, to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            type == .leftMouseDown ? mouseDown(with: event) : mouseUp(with: event)
        }
        #else
        perform(LoomInputEvent(kind: .pointerDown, point: point))
        perform(LoomInputEvent(kind: .pointerUp, point: point))
        #endif
    }
    func click(_ id: String) throws {
        let rect = try XCTUnwrap(pageRect(id: id), id)
        try click(at: CGPoint(x: rect.midX, y: rect.midY))
    }
}

