import Foundation
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import CallEngine
import MediaPlayerCore

public extension AppAction where Input == (any SharedAccountContextProtocol, PresentationGroupCall, PlatformWindow), Output == Void {
    static var callsCorePresentUpgradedConferenceCall: Self { .init("callsCore.presentUpgradedConferenceCall") }
}

public protocol CallHost: SharedAccountContextProtocol {
    var devicesContext: DevicesContext { get }
    var activeWindow: PlatformWindow? { get }
    var currentGroupCall: (any GroupCallContextProtocol)? { get }
    func getCrossAccountCallSession() -> PCallSession?
    func accountContext(for id: AccountRecordId) -> (any AccountContextProtocol)?
    func showCall(with call: PCallSession)
    func removeCall(_ call: PCallSession)
    func joinConference(_ context: any AccountContextProtocol, _ info: GroupCallInfo, _ reference: InternalGroupCallReference) -> Signal<any GroupCallContextProtocol, NoError>
}

public extension SharedAccountContextProtocol {
    var callHost: any CallHost {
        guard let host = self as? any CallHost else { preconditionFailure("calls need a CallHost") }
        return host
    }
}

public struct CallsCoreHooks {
    public static var shared = CallsCoreHooks()
    private let quitting = NotificationCenter.default.observe([Platform.current.application.notification(.willTerminate)], CallInstance.prepareToQuit)

    public var presentScreenCapturePicker: (VideoSourceMacMode, @escaping (DesktopCaptureSelection, Bool) -> Void, DevicesContext, Bool, (any AccountContextProtocol)?) -> (any DesktopCapturePicker)? = { _, _, _, _, _ in nil }
    public var notice: (PlatformWindow, String, [String], @escaping (String?) -> Void) -> Void = { _, _, _, _ in }
    public var makeVideoSource: (Signal<CallPicture, NoError>) -> AnyObject? = { _ in nil }
    public var streamPlayer: (any MediaPartsPlayer.Type)?
}
