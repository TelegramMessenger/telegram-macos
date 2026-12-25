import Foundation
import PlatformServices

public final class LinuxPasskeys: PlatformPasskeys {
    private let devices: SecurityKeyDevices
    private let dialog: SecurityKeyDialog
    private let limits: SecurityKeyCeremony.Limits
    private let text: (LinuxPasskeyText) -> String
    private let show: (LinuxPasskeyText?) -> Void
    private let parentWindow: (PlatformWindow?) -> String?
    private let deliver: (@escaping () -> Void) -> Void
    private let queue = DispatchQueue(label: "org.telegram.passkeys", qos: .userInitiated)
    private let lock = NSLock()
    private var last: SecurityKeyCeremony?

    init(devices: SecurityKeyDevices, dialog: SecurityKeyDialog, limits: SecurityKeyCeremony.Limits = SecurityKeyCeremony.Limits(), text: @escaping (LinuxPasskeyText) -> String,
         show: @escaping (LinuxPasskeyText?) -> Void, parentWindow: @escaping (PlatformWindow?) -> String?, deliver: @escaping (@escaping () -> Void) -> Void) {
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
        let clientData = PlatformPasskeyClientData(.signIn, relyingParty: relyingParty, challenge: challenge)
        start(clientData, in: anchor, { try $0.signIn($1) }, completion: { completion(try? $0.get()) })
    }

    public func register(_ request: PlatformPasskeyRegistrationRequest, anchor: PlatformWindow, completion: @escaping (Result<PlatformPasskeyRegistration, PlatformPasskeyError>) -> Void) -> PlatformObservation {
        let hasUser = (1 ... 64).contains(request.userID.count)
        let clientData = hasUser ? PlatformPasskeyClientData(.registration, relyingParty: request.relyingParty, challenge: request.challenge) : nil
        let ceremony = start(clientData, in: anchor, { try $0.register(request, $1) }, completion: { completion($0.mapError { $0 == .cancelled ? .cancelled : .failed }) })
        return PlatformBlockObservation { ceremony?.cancel() }
    }

    @discardableResult
    private func start<Answer>(_ clientData: PlatformPasskeyClientData?, in window: PlatformWindow?, _ work: @escaping (SecurityKeyCeremony, PlatformPasskeyClientData) throws -> Answer,
                               completion: @escaping (Result<Answer, SecurityKeyFailure>) -> Void) -> SecurityKeyCeremony? {
        guard let clientData = clientData else {
            deliver { completion(.failure(.malformed)) }
            return nil
        }
        let ceremony = SecurityKeyCeremony(devices: devices, dialog: dialog, limits: limits, parentWindow: parentWindow(window), text: text, show: show)
        let closing = (window as? PortalParentWindow)?.observeClose { ceremony.cancel() }
        let previous: SecurityKeyCeremony? = lock.withLock {
            defer { last = ceremony }
            return last
        }
        previous?.cancel()
        queue.async { [show, deliver] in
            let result = Result { try work(ceremony, clientData) }.mapError { $0 as? SecurityKeyFailure ?? .malformed }
            if case let .failure(failure) = result { show(failure.text(for: clientData.relyingParty)) } else { show(nil) }
            deliver {
                closing?.cancel()
                completion(result)
            }
        }
        return ceremony
    }
}

#if os(Linux)
public extension LinuxPasskeys {
    convenience init(notifications: @escaping () -> PlatformNotifications = { Platform.current.notifications }, text: @escaping (LinuxPasskeyText) -> String = { $0.english },
                     parentWindow: @escaping (PlatformWindow?) -> String? = { ($0 as? PortalParentWindow)?.portalIdentifier },
                     deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.init(devices: SecurityKeyDevices(), dialog: Pinentry(), text: text, show: { notice in
            deliver { LinuxPasskeys.show(notice.map(text), title: text(.title), on: notifications()) }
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
    func text(for relyingParty: String) -> LinuxPasskeyText? {
        switch self {
        case .cancelled: return nil
        case .timedOut, .status(0x2f), .status(0x3a): return .timedOut
        case .noAccess: return .noAccess
        case .noPINProgram: return .noPINProgram
        case .status(0x28): return .keyFull
        case .status(0x2e): return .noPasskey(relyingParty: relyingParty)
        case .status(0x32): return .pinBlocked
        case .status(0x34): return .pinPaused
        case .status(0x35), .status(0x36): return .pinMissing
        case .status(0x37): return .pinExpired
        default: return .failed
        }
    }
}
