import Foundation
import PlatformServices

public final class LinuxPasskeys: PlatformPasskeys {
    private let relyingParties: Set<String>
    private let devices: SecurityKeyDevices
    private let dialog: SecurityKeyDialog
    private let limits: SecurityKeyCeremony.Limits
    private let text: (LinuxPasskeyText, PlatformPasskeyClientData) -> String
    private let show: (LinuxPasskeyText?, PlatformPasskeyClientData) -> Void
    private let parentWindow: (PlatformWindow?) -> String?
    private let deliver: (@escaping () -> Void) -> Void
    private let queue = DispatchQueue(label: "org.telegram.passkeys", qos: .userInitiated)
    private let lock = NSLock()
    private var last: SecurityKeyCeremony?

    init(relyingParties: Set<String>, devices: SecurityKeyDevices, dialog: SecurityKeyDialog, limits: SecurityKeyCeremony.Limits = SecurityKeyCeremony.Limits(),
         text: @escaping (LinuxPasskeyText, PlatformPasskeyClientData) -> String, show: @escaping (LinuxPasskeyText?, PlatformPasskeyClientData) -> Void,
         parentWindow: @escaping (PlatformWindow?) -> String?, deliver: @escaping (@escaping () -> Void) -> Void) {
        self.relyingParties = relyingParties
        self.devices = devices
        self.dialog = dialog
        self.limits = limits
        self.text = text
        self.show = show
        self.parentWindow = parentWindow
        self.deliver = deliver
    }

    public var isAvailable: Bool { devices.isReachable() }

    public func assert(relyingParty: String, challenge: Data, anchor: PlatformWindow?, completion: @escaping (PlatformPasskeyAssertion?) -> Void) {
        start(clientData(.signIn, relyingParty, challenge), in: anchor, { try $0.signIn() }, completion: { completion(try? $0.get()) })
    }

    public func register(_ request: PlatformPasskeyRegistrationRequest, anchor: PlatformWindow, completion: @escaping (Result<PlatformPasskeyRegistration, PlatformPasskeyError>) -> Void) -> PlatformObservation {
        let hasUser = (1 ... 64).contains(request.userID.count)
        let clientData = hasUser ? self.clientData(.registration, request.relyingParty, request.challenge) : nil
        let ceremony = start(clientData, in: anchor, { try $0.register(userID: request.userID, name: request.userName) }, completion: { completion($0.mapError { $0 == .cancelled ? .cancelled : .failed }) })
        return PlatformBlockObservation { ceremony?.cancel() }
    }

    public func cancel() {
        guard let ceremony = lock.withLock({ last }) else { return }
        ceremony.cancel()
        let ended = DispatchSemaphore(value: 0)
        queue.async { ended.signal() }
        _ = ended.wait(timeout: .now() + 1)
        show(nil, ceremony.clientData)
    }

    private func clientData(_ ceremony: PlatformPasskeyClientData.Ceremony, _ relyingParty: String, _ challenge: Data) -> PlatformPasskeyClientData? {
        relyingParties.contains(relyingParty) ? PlatformPasskeyClientData(ceremony, relyingParty: relyingParty, challenge: challenge) : nil
    }

    @discardableResult
    private func start<Answer>(_ clientData: PlatformPasskeyClientData?, in window: PlatformWindow?, _ work: @escaping (SecurityKeyCeremony) throws -> Answer,
                               completion: @escaping (Result<Answer, SecurityKeyFailure>) -> Void) -> SecurityKeyCeremony? {
        guard let clientData = clientData else {
            deliver { completion(.failure(.malformed)) }
            return nil
        }
        let ceremony = SecurityKeyCeremony(clientData, devices: devices, dialog: dialog, limits: limits, parentWindow: parentWindow(window), text: text) { [show, deliver] notice, request in
            deliver { show(notice, request) }
        }
        let closing = (window as? PortalParentWindow)?.observeClose { ceremony.cancel() }
        let previous: SecurityKeyCeremony? = lock.withLock {
            defer { last = ceremony }
            return last
        }
        previous?.cancel()
        queue.async { [show, deliver] in
            let result = Result { try work(ceremony) }.mapError { $0 as? SecurityKeyFailure ?? .malformed }
            deliver {
                if case let .failure(failure) = result { show(failure.text, clientData) } else { show(nil, clientData) }
                closing?.cancel()
                completion(result)
            }
        }
        return ceremony
    }
}

#if os(Linux)
public extension LinuxPasskeys {
    convenience init(relyingParties: Set<String>, notifications: @escaping () -> PlatformNotifications = { Platform.current.notifications },
                     text: @escaping (LinuxPasskeyText, PlatformPasskeyClientData) -> String = { $0.english(for: $1) },
                     parentWindow: @escaping (PlatformWindow?) -> String? = { ($0 as? PortalParentWindow)?.portalIdentifier },
                     deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.init(relyingParties: relyingParties, devices: SecurityKeyDevices(), dialog: Pinentry(), text: text, show: { notice, request in
            LinuxPasskeys.show(notice.map { text($0, request) }, title: text(.title, request), on: notifications())
        }, parentWindow: parentWindow, deliver: deliver)
    }
}
#endif

extension LinuxPasskeys {
    static func show(_ notice: String?, title: String, on notifications: PlatformNotifications) {
        let identifier = "passkey"
        guard let notice = notice else {
            notifications.removePending(identifiers: [identifier])
            return notifications.removeDelivered(identifiers: [identifier])
        }
        notifications.post(PlatformNotificationRequest(identifier: identifier, title: title, body: notice, hasActionButton: false), completion: nil)
    }
}

private extension SecurityKeyFailure {
    var text: LinuxPasskeyText? {
        switch self {
        case .cancelled: return nil
        case .timedOut, .status(0x2f), .status(0x3a): return .timedOut
        case .noAccess: return .noAccess
        case .noPINProgram: return .noPINProgram
        case .status(0x28): return .keyFull
        case .status(0x2e): return .noPasskey
        case .status(0x32): return .pinBlocked
        case .status(0x34): return .pinPaused
        case .status(0x35), .status(0x36): return .pinMissing
        case .status(0x37): return .pinExpired
        default: return .failed
        }
    }
}
