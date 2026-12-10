import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramCallsCore
import PrivateCallScreen

public protocol PhoneCallScreenHost: SharedAccountContextProtocol {
    var peerCall: PeerCallScreen? { get set }
}

public enum ConferenceCallJoinResult {
    case success(any GroupCallContextProtocol)
    case fail
    case samePeer(any GroupCallContextProtocol)
}

public extension AppAction where Input == (Window, String, Set<PeerId>), Output == Signal<[PeerId], NoError> {
    static var phoneCallSelectModalPeers: Self { .init("phoneCall.selectModalPeers") }
}

public extension AppAction where Input == (Window, String, Int32, String, () -> Void, String), Output == Signal<[PeerId], NoError> {
    static var phoneCallSelectNewCallPeers: Self { .init("phoneCall.selectNewCallPeers") }
}

public extension AppAction where Input == (GroupCallInfo, InternalGroupCallReference), Output == Signal<ConferenceCallJoinResult, NoError> {
    static var phoneCallRequestOrJoinConferenceCall: Self { .init("phoneCall.requestOrJoinConferenceCall") }
}

public struct PhoneCallUIHooks {
    public let callScreenHost: (any SharedAccountContextProtocol) -> (any PhoneCallScreenHost)?
    public let getCrossAccountCallSession: (any SharedAccountContextProtocol) -> PCallSession?
    public let getCrossAccountGroupCall: (any SharedAccountContextProtocol) -> (any GroupCallContextProtocol)?
    public let groupCallMinFullScreenSize: () -> NSSize
    public let applyGroupCallResult: (any SharedAccountContextProtocol, any GroupCallContextProtocol) -> Void
    public let isPasscodeLocked: () -> Bool

    public init(callScreenHost: @escaping (any SharedAccountContextProtocol) -> (any PhoneCallScreenHost)?,
                getCrossAccountCallSession: @escaping (any SharedAccountContextProtocol) -> PCallSession?,
                getCrossAccountGroupCall: @escaping (any SharedAccountContextProtocol) -> (any GroupCallContextProtocol)?,
                groupCallMinFullScreenSize: @escaping () -> NSSize,
                applyGroupCallResult: @escaping (any SharedAccountContextProtocol, any GroupCallContextProtocol) -> Void,
                isPasscodeLocked: @escaping () -> Bool = { false }) {
        self.callScreenHost = callScreenHost
        self.getCrossAccountCallSession = getCrossAccountCallSession
        self.getCrossAccountGroupCall = getCrossAccountGroupCall
        self.groupCallMinFullScreenSize = groupCallMinFullScreenSize
        self.applyGroupCallResult = applyGroupCallResult
        self.isPasscodeLocked = isPasscodeLocked
    }

    private static var _shared: PhoneCallUIHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: PhoneCallUIHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("PhoneCallUIHooks.install must be called before call screens are used")
        return .placeholder
    }

    public static func install(_ hooks: PhoneCallUIHooks) {
        assert(Thread.isMainThread, "PhoneCallUIHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = PhoneCallUIHooks(callScreenHost: { _ in
        nil
    }, getCrossAccountCallSession: { _ in
        nil
    }, getCrossAccountGroupCall: { _ in
        nil
    }, groupCallMinFullScreenSize: {
        NSMakeSize(700, 540)
    }, applyGroupCallResult: { _, _ in
    })
}
