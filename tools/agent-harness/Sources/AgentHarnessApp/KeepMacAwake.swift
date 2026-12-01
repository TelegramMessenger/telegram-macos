import Foundation
import IOKit.pwr_mgt

protocol PowerAssertionClient {
    func create(reason: String) -> (status: IOReturn, id: IOPMAssertionID)
    func isActive(_ id: IOPMAssertionID) -> Bool
    func release(_ id: IOPMAssertionID) -> IOReturn
}

struct IOKitPowerAssertionClient: PowerAssertionClient {
    func create(reason: String) -> (status: IOReturn, id: IOPMAssertionID) {
        var id = IOPMAssertionID(kIOPMNullAssertionID)
        let status = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &id)
        return (status, id)
    }

    func isActive(_ id: IOPMAssertionID) -> Bool {
        guard let properties = IOPMAssertionCopyProperties(id)?.takeRetainedValue() as? [String: Any], let level = properties[kIOPMAssertionLevelKey] as? NSNumber else { return false }
        return level.uint32Value == kIOPMAssertionLevelOn
    }

    func release(_ id: IOPMAssertionID) -> IOReturn {
        return IOPMAssertionRelease(id)
    }
}

@MainActor
final class KeepMacAwake {
    static let key = "keepMacAwake"
    private(set) var isEnabled: Bool
    private let defaults: UserDefaults
    private let client: any PowerAssertionClient
    private let log: (String) -> Void
    private var assertion: IOPMAssertionID?
    private var timer: Timer?
    private var stopped = false

    init(defaults: UserDefaults, client: any PowerAssertionClient, log: @escaping (String) -> Void) {
        self.defaults = defaults
        self.client = client
        self.log = log
        isEnabled = defaults.bool(forKey: Self.key)
        log("keep Mac awake: \(isEnabled ? "on" : "off")")
        refresh()
    }

    deinit {
        timer?.invalidate()
        if let assertion {
            let status = client.release(assertion)
            if status != kIOReturnSuccess && status != kIOReturnNotFound && status != kIOReturnBadArgument {
                log("keep Mac awake: assertion release failed (\(status))")
            }
        }
    }

    func setEnabled(_ value: Bool) {
        guard !stopped else { return }
        if isEnabled != value {
            isEnabled = value
            defaults.set(value, forKey: Self.key)
            log("keep Mac awake: \(value ? "on" : "off")")
        }
        refresh()
    }

    func refresh() {
        defer { updateMonitoring() }
        guard isEnabled && !stopped else {
            releaseAssertion()
            return
        }
        if let assertion {
            guard !client.isActive(assertion) else { return }
            log("keep Mac awake: assertion lost or inactive, recreating")
            guard releaseAssertion() else { return }
        }
        let result = client.create(reason: L10n.tr("power.assertion.reason"))
        guard result.status == kIOReturnSuccess else {
            log("keep Mac awake: assertion create failed (\(result.status))")
            return
        }
        assertion = result.id
    }

    func stop() {
        if !stopped && isEnabled {
            log("keep Mac awake: off (quitting)")
        }
        stopped = true
        refresh()
    }

    @discardableResult
    private func releaseAssertion() -> Bool {
        guard let assertion else { return true }
        let status = client.release(assertion)
        guard status == kIOReturnSuccess || status == kIOReturnNotFound || status == kIOReturnBadArgument else {
            log("keep Mac awake: assertion release failed (\(status))")
            return false
        }
        self.assertion = nil
        return true
    }

    private func updateMonitoring() {
        guard !stopped && (isEnabled || assertion != nil) else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
