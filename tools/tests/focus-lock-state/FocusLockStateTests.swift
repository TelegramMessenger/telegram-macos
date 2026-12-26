import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#else
let kCGSessionOnConsoleKey = "console", kCGSessionLoginDoneKey = "logged-in"
#endif

// INSERT_STATE

enum MacPlatform {
    // INSERT_CONSOLE
}

// Side effects unrelated to the catalog are inert in this executable.
public protocol AppAccountContext {}
enum PlatformWorkspaceEvent { case screenDidLock, sessionDidResignActive }
enum PasscodeSession { static func setApplicationAvailable(_ value: Bool) {} }
enum LocalAgentAccountLifecycle { static func accountsRemoved(_ ids: Set<Int64>?) {} }
final class LocalAgentPasscodeGate {
    static let shared = LocalAgentPasscodeGate()
    func setLocked(_ value: Bool) {}
}
final class MediaBoxPlaintextLeaseStore {
    static let shared = MediaBoxPlaintextLeaseStore()
    func purgeAll() {}
}
final class Presence { func update() {} }
struct Changes { func set(_ state: AppLockState) {} }
struct Deferral { func updateLocked(_ value: Bool) {} }

final class AppLock {
    // INSERT_HOST
    var state = AppLockState(), isResolved = false
    var host: Host?
    var absences: Set<PlatformWorkspaceEvent> = []
    let changes = Changes(), deferral = Deferral()

    // INSERT_UPDATE
    // INSERT_LEAVE
    // INSERT_RETURN

    func lock() {
        // INSERT_REQUEST
    }

    func finishCheck(shouldLock: Bool) {
        let deliver = { [weak self] in
            // INSERT_NO_PASSCODE
        }
        deliver()
    }

    func resolve(isLocked: Bool) {
        guard let host else { fatalError("Missing host") }
        // INSERT_RESOLVE
    }
}

struct AccountRecordId { let int64: Int64 }
struct Accounts { var accounts: [(AccountRecordId, Int)] = [] }

final class LockStateHarness {
    let lock = AppLock()
    let catalogAccessUpdated: (Bool) -> Void
    var checkingLock = false, erased = false
    var publishedAccounts: Set<Int64>?
    var activeAccounts = Accounts()
    var onAgentAccess: ((AppLockState) -> Void)?

    init(catalogAccessUpdated: @escaping (Bool) -> Void) {
        self.catalogAccessUpdated = catalogAccessUpdated
        let presence = Presence()
        var host = AppLock.Host(windows: { [] }, hideContent: { _ in }, erase: { false })
        // INSERT_CALLBACKS
        lock.host = host
    }

    func applyAgentAccess(for state: AppLockState) { onAgentAccess?(state) }

    func active(_ ids: [Int64]) {
        activeAccounts.accounts = ids.map { (AccountRecordId(int64: $0), 0) }
        publishCatalogAccess()
    }

    func published(_ ids: Set<Int64>?) {
        publishedAccounts = ids
        publishCatalogAccess()
    }

    // INSERT_PUBLISH
}

func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}

final class AccessEvents {
    var values: [Bool] = []
    var latest: Bool { values.last ?? false }
    func record(_ value: Bool) { values.append(value) }
}

func makeState(resolved: Bool = true) -> (LockStateHarness, AccessEvents) {
    let events = AccessEvents()
    let state = LockStateHarness(catalogAccessUpdated: events.record)
    state.active([17])
    state.published([17])
    require(!events.values.isEmpty && !events.values.contains(true), "Startup must deny before lock resolution")
    if resolved {
        state.lock.resolve(isLocked: false)
        require(events.latest, "Resolved unlock with a matching catalog must grant")
    }
    return (state, events)
}

func testConsoleSession() {
    let active = MacPlatform.isActiveConsoleSession
    require(!active(nil) && !active([:]), "Missing console evidence must deny")
    require(!active([kCGSessionOnConsoleKey: false, kCGSessionLoginDoneKey: true]), "Inactive console must deny")
    require(!active([kCGSessionOnConsoleKey: true, kCGSessionLoginDoneKey: false]), "Incomplete login must deny")
    var session: [String: Any] = [kCGSessionOnConsoleKey: true, kCGSessionLoginDoneKey: true]
    require(active(session), "The lock key can be absent on an active console")
    session["CGSSessionScreenIsLocked"] = true
    require(!active(session), "An explicit screen lock must deny")
    session["CGSSessionScreenIsLocked"] = "unknown"
    require(!active(session), "Malformed lock evidence must deny")
    session["CGSSessionScreenIsLocked"] = false
    require(active(session), "The active unlocked console should permit")
}

func testColdStart() {
    let (state, events) = makeState(resolved: false)
    state.lock.update { $0.isScreenLocked = true }
    state.lock.resolve(isLocked: false)
    require(!events.values.contains(true), "Passcode resolution cannot override a locked screen")
    state.lock.update { $0.isScreenLocked = false }
    require(events.latest, "Unlock should publish the matching catalog")

    let (other, second) = makeState(resolved: false)
    other.lock.resolve(isLocked: true)
    require(!second.values.contains(true), "Locked startup must not briefly publish the catalog")
    other.lock.resolve(isLocked: false)
    require(second.latest, "Authenticated unlock should restore access")
}

func testCatalogAccounts() {
    let (state, events) = makeState()
    state.published(nil)
    require(!events.latest, "An unavailable catalog must deny")
    state.active([])
    state.published([])
    require(!events.latest, "Empty accounts must deny even if the snapshot matches")
    state.active([17, 23])
    state.published([17])
    require(!events.latest, "A newly added account invalidates an older snapshot")
    state.published([23, 17])
    require(events.latest, "Account order must not affect membership")
    state.active([23])
    require(!events.latest, "A removed account invalidates a snapshot containing it")
    state.published([23])
    require(events.latest, "A fresh matching snapshot restores access")
}

func testPendingChallenge() {
    let (state, events) = makeState()
    state.lock.lock()
    require(!events.latest, "The transaction must revoke access before returning")
    state.published([17])
    require(!events.latest, "Catalog completion cannot bypass a pending check")
    state.lock.finishCheck(shouldLock: false)
    require(events.latest, "No-passcode resolution should restore access")
    let start = events.values.count
    state.lock.leave(.screenDidLock)
    state.lock.comeBack(from: .screenDidLock)
    state.lock.finishCheck(shouldLock: true)
    state.lock.host?.willLock()
    state.lock.resolve(isLocked: true)
    require(!events.values.dropFirst(start).contains(true), "Screen unlock cannot bypass a pending passcode")
    state.lock.resolve(isLocked: false)
    require(events.latest, "Both unlocks should restore access")
}

func testOverlappingLocks() {
    let (state, events) = makeState()
    state.lock.resolve(isLocked: true)
    state.lock.leave(.screenDidLock)
    state.lock.leave(.sessionDidResignActive)
    state.lock.resolve(isLocked: false)
    require(!events.latest, "Telegram unlock cannot override the screen lock")
    state.lock.comeBack(from: .screenDidLock)
    require(!events.latest, "An inactive session must remain denied")
    state.lock.comeBack(from: .sessionDidResignActive)
    require(events.latest, "Returning to the active unlocked session restores access")
}

func testRevocationOrder() {
    let (state, events) = makeState()
    state.lock.host?.willLock()
    require(!events.latest, "The catalog must close before lock UI is presented")
    state.lock.resolve(isLocked: false)
    var observed: [Bool] = []
    state.onAgentAccess = { _ in observed.append(events.latest) }
    state.lock.update { $0.isScreenLocked = true }
    require(observed == [false], "Lock updates must revoke before other host callbacks")
}

func testWipe() {
    let (state, events) = makeState()
    let start = events.values.count
    state.lock.host?.erased()
    require(!events.latest, "Erasing local data must revoke immediately")
    state.lock.resolve(isLocked: false)
    state.active([17])
    state.published([17])
    require(!events.values.dropFirst(start).contains(true), "Late lock and catalog callbacks cannot undo a wipe")
}

testConsoleSession()
testColdStart()
testCatalogAccounts()
testPendingChallenge()
testOverlappingLocks()
testRevocationOrder()
testWipe()
print("7 Focus catalog lock transition tests passed")
