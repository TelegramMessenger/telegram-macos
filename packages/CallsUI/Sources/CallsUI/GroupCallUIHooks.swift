import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramCallsCore
import TelegramTheme
import LoomCore

public enum GroupCallJoinResult {
    case success(any GroupCallContextProtocol)
    case fail
    case samePeer(any GroupCallContextProtocol)
}

public extension AppAction where Input == (GroupCallInfo, InternalGroupCallReference), Output == Signal<GroupCallJoinResult, NoError> {
    static var callsRequestOrJoinConferenceCall: Self { .init("calls.requestOrJoinConferenceCall") }
}

public extension AppAction where Input == (String, TelegramPresentationTheme, Set<PeerId>), Output == ModalViewController? {
    static var callsMakeShareLinkModal: Self { .init("calls.makeShareLinkModal") }
}

public struct GroupCallUIHooks {
    public let applyGroupCallResult: (any SharedAccountContextProtocol, any GroupCallContextProtocol) -> Void
    public let implementDateSelectorFunctions: (LoomLibraries, (any AccountContextProtocol)?, Int, Bool) -> Void

    public init(applyGroupCallResult: @escaping (any SharedAccountContextProtocol, any GroupCallContextProtocol) -> Void,
                implementDateSelectorFunctions: @escaping (LoomLibraries, (any AccountContextProtocol)?, Int, Bool) -> Void = { _, _, _, _ in }) {
        self.applyGroupCallResult = applyGroupCallResult
        self.implementDateSelectorFunctions = implementDateSelectorFunctions
    }

    private static var _shared: GroupCallUIHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: GroupCallUIHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("GroupCallUIHooks.install must be called before group call screens are used")
        return .placeholder
    }

    public static func install(_ hooks: GroupCallUIHooks) {
        assert(Thread.isMainThread, "GroupCallUIHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = GroupCallUIHooks(applyGroupCallResult: { _, _ in
    })
}
