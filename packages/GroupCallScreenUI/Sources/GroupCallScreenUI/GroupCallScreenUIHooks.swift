import Foundation
import LoomCore
import PlatformServices
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramTheme
import InputDataUI
import InputView
import LoomUI
import TelegramUtils

public extension AppAction where Input == Void, Output == Bool {
    static var groupCallIsExternalChatOpen: Self { .init("groupCall.isExternalChatOpen") }
}

public protocol GroupCallRichInput: AnyObject {
    var focusTarget: LoomFocusTarget? { get }
    func applyTransform(_ reason: InputViewTransformReason)
    func insertRichText(_ text: Updated_ChatTextInputState)
}

public protocol GroupCallDesktopCapturerPicker: AnyObject {
    var mode: VideoSourceMacMode { get }
    func matchLevel(of window: PlatformWindow)
    func orderFrontPicker()
    func orderOutPicker()
    func updateDefaultMuted(_ muted: Bool)
}

public enum GroupCallScreenUIHooks {
    public static var forceUpdateStatusBarIconByDockTile: (any SharedAccountContextProtocol) -> Void = { _ in }
    public static var getCrossAccountGroupCall: (any SharedAccountContextProtocol) -> GroupCallContext? = { _ in nil }
    public static var updateCurrentGroupCallValue: (any SharedAccountContextProtocol, GroupCallContext?) -> Void = { _, _ in }
    public static var showGroupCall: (any SharedAccountContextProtocol, GroupCallContext) -> Void = { _, _ in }
    public static var groupCallContext: (any SharedAccountContextProtocol) -> Signal<GroupCallContext?, NoError> = { _ in .single(nil) }
    public static var currentCall: (any SharedAccountContextProtocol) -> CallSessionInternalId? = { _ in nil }
    public static var makeNewVoiceChatConfirmation: (any AccountContextProtocol, PeerId?) -> Signal<Bool, NoError> = { _, _ in .complete() }
    public static var selectGroupCallJoiner: (any AccountContextProtocol, PeerId, @escaping (PeerId, Date?, Bool) -> Void, Bool) -> Void = { _, _, _, _ in }
    public static var isCallActionBlockedByPasscodeLock: (AppLockState, PlatformWindow) -> Bool = { _, _ in true }
    public static var presentDesktopCapturerWindow: (VideoSourceMacMode, @escaping (DesktopCaptureSelection, Bool) -> Void, DevicesContext, Bool, (any AccountContextProtocol)?) -> (any GroupCallDesktopCapturerPicker)? = { _, _, _, _, _ in nil }
    public static var findRichInput: (LoomHost, String) -> (any GroupCallRichInput)? = { _, _ in nil }
}
