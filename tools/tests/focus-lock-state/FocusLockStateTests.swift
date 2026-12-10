import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fatalError(message)
    }
}

final class AccessEvents {
    var values: [Bool] = []
    var latest: Bool { values.last ?? false }
    func record(_ value: Bool) { values.append(value) }
}

func makeState(verified: Bool = true) -> (LockStateHarness, AccessEvents) {
    let events = AccessEvents()
    let state = LockStateHarness(initialUnlockVerified: verified, catalogAccessUpdated: events.record)
    state.updateCatalogAccounts(active: [17])
    state.updateCatalogAccounts(published: [17])
    _ = state.observeScreenLock(false)
    return (state, events)
}

func request(_ id: UUID, _ locked: Bool) -> PasscodeLockRequest {
    PasscodeLockRequest(id: id, shouldLock: locked)
}

func testUnverifiedStartup() {
    let (state, events) = makeState(verified: false)
    require(!events.latest, "Unverified startup must deny access")
    let id = state.beginPasscodeLockRequest()!
    require(state.receivePasscodeLockRequest(request(id, false)), "Current result must be consumed")
    require(!events.latest, "A false timeout or no-passcode result cannot authenticate startup")
    require(state.receivePasscodeLockRequest(request(id, true)), "Lock must be accepted")
    state.completePasscodeLockRequest(request(id, false), authenticated: true)
    require(events.latest, "Authenticated unlock must grant access")
}

func testVerifiedStartup() {
    let (_, events) = makeState()
    require(!events.values.dropLast().contains(true) && events.latest, "Only explicit verified startup may grant access")
}

func testDelayedLockAndSettings() {
    let (state, events) = makeState()
    let id = state.beginPasscodeLockRequest()!
    require(!events.latest, "Pending lock must deny access before transaction result")
    require(state.receivePasscodeLockRequest(request(id, true)), "Current lock must be accepted")
    require(state._lockedValue.passcodeLock, "Lock must take effect before settings/UI completion")
    require(!events.latest, "Waiting for settings/UI must retain denial")
    require(state.beginPasscodeLockRequest() == nil, "An established lock cannot be replaced")
    state.completePasscodeLockRequest(request(id, false), authenticated: true)
    require(events.latest, "Verified unlock should restore access")
}

func testNoPasscodeRequest() {
    let (state, events) = makeState()
    let id = state.beginPasscodeLockRequest()!
    require(!events.latest, "Even no-passcode requests deny while unresolved")
    require(state.receivePasscodeLockRequest(request(id, false)), "No-passcode result must be accepted")
    require(events.latest, "No-passcode resolution must not leave access permanently denied")
}

func testStaleRequestResults() {
    let (state, events) = makeState()
    let old = state.beginPasscodeLockRequest()!
    let current = state.beginPasscodeLockRequest()!
    require(!state.receivePasscodeLockRequest(request(old, false)), "Stale false must be discarded")
    require(!events.latest, "Stale false must not clear a newer pending denial")
    require(!state.receivePasscodeLockRequest(request(old, true)), "Stale true must also be discarded")
    state.completePasscodeLockRequest(request(old, false), authenticated: true)
    require(!events.latest, "Stale unlock completion must be ignored")
    require(state.receivePasscodeLockRequest(request(current, true)), "Newest lock must be accepted")
    require(!state.receivePasscodeLockRequest(request(current, false)), "Queued timer false must not cancel the active unlock listener")
    require(!state.receivePasscodeLockRequest(request(current, true)), "Repeated true must not present another lock controller")
    require(!events.latest && state._lockedValue.passcodeLock, "Timer false cannot clear a real passcode lock")
}

func testScreenUnlockBeforePasscodeResolution() {
    let (state, events) = makeState()
    state.updateLocked { $0.withUpdatedScreenLock(true) }
    let id = state.beginPasscodeLockRequest()!
    state.updateLocked { $0.withUpdatedScreenLock(false) }
    require(!events.latest, "Screen unlock cannot bypass pending Telegram challenge")
    require(state.receivePasscodeLockRequest(request(id, true)), "Telegram lock must still apply")
    require(!events.latest, "Unlocked screen is insufficient for Telegram access")
    state.completePasscodeLockRequest(request(id, false), authenticated: true)
    require(events.latest, "Both screen and Telegram unlock restore access")
}

func testScreenLockDuringAuthenticatedUnlock() {
    let (state, events) = makeState()
    let id = state.beginPasscodeLockRequest()!
    require(state.receivePasscodeLockRequest(request(id, true)), "Lock must be consumed")
    state.updateLocked { $0.withUpdatedScreenLock(true) }
    state.completePasscodeLockRequest(request(id, false), authenticated: true)
    require(!events.latest, "Passcode success cannot override the screen lock")
    state.updateLocked { $0.withUpdatedScreenLock(false) }
    require(events.latest, "Screen unlock restores access after passcode success")
}

func testLogoutRevokesPendingCompletions() {
    let (state, events) = makeState()
    let id = state.beginPasscodeLockRequest()!
    require(state.receivePasscodeLockRequest(request(id, true)), "Lock must be accepted")
    state.localWipeOutcome = .single(true)
    state.didCommitLocalWipe()
    require(!events.latest, "Logout must revoke immediately")
    state.completePasscodeLockRequest(request(id, false), authenticated: true)
    require(!events.latest, "Late authenticated completion cannot undo logout")
    require(!state.receivePasscodeLockRequest(request(id, false)), "Late transaction result must be ignored")
    state.updateLocked { $0.withUpdatedScreenLock(false) }
    require(!events.latest, "Screen updates cannot undo logout")
}

func testCallbackRevocationOrder() {
    let (state, events) = makeState()
    var observed: [Bool] = []
    state.didUpdateLocked = { _ in observed.append(events.latest) }
    let id = state.beginPasscodeLockRequest()!
    require(state.receivePasscodeLockRequest(request(id, true)), "Lock must be accepted")
    require(observed == [false], "Catalog access must revoke before existing UI callbacks")
}

func testCurrentConsoleEvidence() {
    let active = [kCGSessionOnConsoleKey: true, kCGSessionLoginDoneKey: true]
    require(screenLockState(session: nil) { false } == nil, "Missing session is unknown")
    require(screenLockState(session: [:]) { false } == nil, "Incomplete session is unknown")
    require(screenLockState(session: active) { nil } == nil, "Missing lock evidence cannot grant")
    require(screenLockState(session: active) { true } == true, "Initially locked console")
    require(screenLockState(session: active) { false } == false, "Confirmed unlocked console")
    require(screenLockState(session: active.merging(["CGSSessionScreenIsLocked": true]) { _, b in b }) { false } == true, "Session lock takes priority")
    require(screenLockState(session: [kCGSessionOnConsoleKey: false, kCGSessionLoginDoneKey: true]) { false } == true, "Inactive GUI session denies")
    require(screenLockState(session: [kCGSessionOnConsoleKey: true, kCGSessionLoginDoneKey: false]) { false } == true, "Incomplete login denies")

    let states = [false, true].flatMap { screen in
        [false, true].map { LockNotificationsData(screenLock: screen, passcodeLock: $0) }
    }
    for (index, lhs) in states.enumerated() {
        for (other, rhs) in states.enumerated() {
            require((lhs == rhs) == (index == other), "Equality must compare both lock flags")
        }
    }
}

func testColdScreenSnapshot() {
    let events = AccessEvents()
    let state = LockStateHarness(initialUnlockVerified: true, catalogAccessUpdated: events.record)
    state.updateCatalogAccounts(active: [17])
    state.updateCatalogAccounts(published: [17])
    require(!events.latest, "Decryption before screen snapshot cannot grant")
    _ = state.observeScreenLock(nil)
    require(!events.latest, "Unknown screen remains denied")
    require(state.observeScreenLock(true), "An already locked screen requests the Telegram challenge")
    let id = state.beginPasscodeLockRequest()!
    _ = state.observeScreenLock(false)
    require(!events.latest, "Screen unlock still awaits Telegram challenge")
    require(state.receivePasscodeLockRequest(request(id, false)), "No-passcode signal accepted")
    require(events.latest, "Picker opens after verified unlock without Telegram passcode")
    _ = state.observeScreenLock(nil)
    require(!events.latest, "Loss of current screen evidence revokes immediately")
}

func testAutomaticLockAfterManualAndLogout() {
    let (state, _) = makeState()
    let manual = state.beginPasscodeLockRequest()!
    require(state.automaticPasscodeLockRequest(false) == nil, "Timer must not replace a pending manual check")
    require(state.receivePasscodeLockRequest(request(manual, false)), "No passcode at first")
    let automatic = state.automaticPasscodeLockRequest(true)!
    require(state.receivePasscodeLockRequest(automatic), "Timeout still locks after a manual check")
    state.completePasscodeLockRequest(request(automatic.id, false), authenticated: true)
    require(state.automaticPasscodeLockRequest(true) != nil, "Periodic checks survive authenticated unlock")
    state.localWipeOutcome = .single(true)
    state.didCommitLocalWipe()
    require(state.automaticPasscodeLockRequest(true) == nil, "No stale timeout during logout")
    require(state.beginPasscodeLockRequest() == nil, "No manual request can supersede a committed wipe")
}

func testCatalogReplacementAfterWipe() {
    let (old, oldEvents) = makeState()
    old.localWipeOutcome = .single(true)
    old.didCommitLocalWipe()
    old.updateCatalogAccounts(active: [42])
    old.updateCatalogAccounts(published: [42])
    require(!oldEvents.latest, "A committed wipe stays closed even when account views emit again")

    let events = AccessEvents()
    let state = LockStateHarness(initialUnlockVerified: true, catalogAccessUpdated: events.record)
    _ = state.observeScreenLock(false)
    state.updateCatalogAccounts(active: [42])
    require(!events.latest, "New process must wait for its persisted replacement catalog")
    state.updateCatalogAccounts(published: [17, 42])
    require(!events.latest, "Old catalog entries must have been removed")
    state.updateCatalogAccounts(published: [42])
    require(events.latest, "A signed-in replacement can use its own published catalog")
    state.updateCatalogAccounts(active: [])
    require(!events.latest, "Last account removed revokes regardless of publication order")
}

func testMissingWindowDoesNotAuthenticate() {
    let (state, events) = makeState()
    let id = state.beginPasscodeLockRequest()!
    require(state.receivePasscodeLockRequest(request(id, true)), "Lock request must be consumed")
    var ran = false
    require(state.deferUntilPasscodeUnlock { ran = true }, "Locked action must be deferred")
    state.completePasscodeLockRequest(request(id, false), authenticated: false)
    require(!state._lockedValue.passcodeLock, "Empty window set must release the UI lock")
    require(!events.latest && !ran, "Missing lock UI must not authenticate the picker or replay a protected action")
}

func testDeferralAndWipeOrdering() {
    let (state, events) = makeState()
    let id = state.beginPasscodeLockRequest()!
    var replayed = 0
    require(state.deferUntilPasscodeUnlock { replayed = -1 }, "Defer during the transaction")
    require(state.receivePasscodeLockRequest(request(id, true)), "Accept the lock")
    require(state.deferUntilPasscodeUnlock {
        require(events.latest && state.appliedAgentAccess == .open, "Access must already be settled at replay")
        require(!state.deferUntilPasscodeUnlock {}, "Reentrant calls must observe the unlock")
        replayed += 1
    }, "Keep the latest action")
    state.localWipeOutcome = .single(false)
    require(state.appliedAgentAccess == .locked, "Wipe must close the agent")
    state.localWipeOutcome = nil
    require(!events.latest && replayed == 0, "Marker failure leaves the original lock in place")
    state.completePasscodeLockRequest(request(id, false), authenticated: true)
    require(replayed == 1, "Failed wipe allows a verified unlock and exactly one replay")

    let next = state.beginPasscodeLockRequest()!
    require(state.receivePasscodeLockRequest(request(next, true)), "Accept the next lock")
    require(state.deferUntilPasscodeUnlock { replayed += 1 }, "Queue a second action")
    state.localWipeOutcome = .single(true)
    state.didCommitLocalWipe()
    state.completePasscodeLockRequest(request(next, false), authenticated: true)
    require(!events.latest && state.appliedAgentAccess == .locked && replayed == 1, "Committed wipe discards queued actions and stale unlocks")
}

let tests: [(String, () -> Void)] = [
    ("console evidence and lock flag equality", testCurrentConsoleEvidence),
    ("startup screen snapshot", testColdScreenSnapshot),
    ("independent periodic timeout", testAutomaticLockAfterManualAndLogout),
    ("replacement catalog after wipe", testCatalogReplacementAfterWipe),
    ("missing window cannot authenticate", testMissingWindowDoesNotAuthenticate),
    ("deferral and wipe ordering", testDeferralAndWipeOrdering),
    ("unverified startup", testUnverifiedStartup),
    ("verified startup", testVerifiedStartup),
    ("delayed lock and settings", testDelayedLockAndSettings),
    ("no-passcode request", testNoPasscodeRequest),
    ("stale request results", testStaleRequestResults),
    ("screen unlock before challenge", testScreenUnlockBeforePasscodeResolution),
    ("screen lock during verified unlock", testScreenLockDuringAuthenticatedUnlock),
    ("logout and late completion", testLogoutRevokesPendingCompletions),
    ("callback revocation order", testCallbackRevocationOrder),
]
for (name, test) in tests {
    test()
    print("PASS: \(name)")
}
print("All \(tests.count) Focus lock-state scenarios passed")
