import Foundation

var events: [String] = []
var availableControllers: [Bool] = []

func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
}

class NSView {
    var subviews: [NSView] = []
    var isHidden = false {
        didSet { events.append(isHidden ? "hide" : "reveal") }
    }
}

final class ApplicationContainerView: NSView {
    func setSplitHidden(_ value: Bool) { isHidden = value }
}

final class LoomSplitView: NSView {}

class NSWindow {
    var contentView: NSView?
}

final class Window: NSWindow {
    init(root: NSView) {
        super.init()
        contentView = NSView()
        contentView?.subviews = [NSView(), root]
    }
}

enum NoError {}

struct Signal<Value, Failure> {
    let read: () -> Value
    static func single(_ value: Value) -> Self { Self(read: { value }) }
}

final class ValuePromise<Value> {
    private var value: Value
    init(_ value: Value) { self.value = value }
    func set(_ value: Value) { self.value = value }
    func get() -> Signal<Value, NoError> { Signal(read: { self.value }) }
}

final class ModalViewController {
    let onUnlock: () -> Void
    init(onUnlock: @escaping () -> Void) { self.onUnlock = onUnlock }
}

struct Settings {
    let useTouchId = false
}

final class Logger {
    static let shared = Logger()
    func log(_ category: String, _ message: String) { events.append("failure") }
}

func closeAllModals(window: Window) { events.append("close") }

func showModal(with controller: ModalViewController, for window: Window, isOverlay: Bool) {
    events.append("show")
}

func PasscodeLockController(_ accountManager: Int, useTouchId: Bool, logoutImpl: @escaping () -> Void, onUnlock: @escaping () -> Void) -> ModalViewController? {
    events.append("create")
    return availableControllers.removeFirst() ? ModalViewController(onUnlock: onUnlock) : nil
}

//TODOLOOM(focus-lock-window-policy)

//TODOLOOM(focus-lock-window-helper)

final class LockWindowHarness {
    var lockers: [ModalViewController] = []
    func logout() {}

    func present(_ windows: [Window]) -> [Signal<Bool, NoError>] {
        let accountManager = 0
        let settings = Settings()
        var signals: [Signal<Bool, NoError>] = []
        var lockedWindows = Set<ObjectIdentifier>()
        //TODOLOOM(focus-lock-window-presentation)
        for window in windows { lockWindow(window) }
        return signals
    }
}

func testFailedPresentationHidesEveryRoot() {
    let roots: [NSView] = [ApplicationContainerView(), LoomSplitView()]
    let windows = roots.map { Window(root: $0) }
    availableControllers = [false, false]
    events = []
    let manager = LockWindowHarness()
    let signals = manager.present(windows)
    require(roots.allSatisfy { $0.isHidden }, "Account and external roots must hide even without lock UI")
    require(signals.count == 2 && signals.allSatisfy { !$0.read() }, "Failed UI must keep every window unauthenticated")
    require(passcodeLockIsActive(unlockedByWindow: signals.map { $0.read() }, loggedOut: false), "All failed presentations must keep the session locked")
    require(manager.lockers.isEmpty, "Failed UI must not register controllers")
    require(events == ["hide", "close", "create", "failure", "hide", "close", "create", "failure"], "Content must hide before modal dismissal or factory failure")
}

func testDuplicateWindowAndIndependentAuthentication() {
    let root = ApplicationContainerView()
    let external = LoomSplitView()
    let window = Window(root: root)
    let other = Window(root: external)
    availableControllers = [true, true]
    events = []
    let manager = LockWindowHarness()
    let signals = manager.present([window, other, window])
    require(signals.count == 2 && manager.lockers.count == 2, "Duplicate account/primary windows must present once")
    require(signals.allSatisfy { !$0.read() }, "Presentation does not authenticate")
    manager.lockers[0].onUnlock()
    require(signals[0].read() && !signals[1].read(), "One callback must update only its own signal")
    require(!passcodeLockIsActive(unlockedByWindow: signals.map { $0.read() }, loggedOut: false), "Authentication in one window must unlock the shared session")
    require(root.isHidden && external.isHidden, "Unlock callbacks await the coordinated visibility update")
    manager.lockers[1].onUnlock()
    require(signals.allSatisfy { $0.read() }, "Each callback must update its own signal")
    for window in [window, other] { setRootSplitHidden(false, in: window) }
    require(!root.isHidden && !external.isHidden, "Both root types must support restoration")
}

func testSuccessfulWindowAuthenticatesSharedSession() {
    availableControllers = [true, false]
    let manager = LockWindowHarness()
    let signals = manager.present([Window(root: ApplicationContainerView()), Window(root: LoomSplitView())])
    manager.lockers[0].onUnlock()
    require(signals[0].read() && !signals[1].read(), "A failed factory must not manufacture its own authentication event")
    require(!passcodeLockIsActive(unlockedByWindow: signals.map { $0.read() }, loggedOut: false), "A failed external factory must not trap a session authenticated in another window")
    require(LockWindowHarness().present([]).isEmpty, "No window cannot create authentication evidence")
}

testFailedPresentationHidesEveryRoot()
testDuplicateWindowAndIndependentAuthentication()
testSuccessfulWindowAuthenticatesSharedSession()
print("All 3 Focus lock-window orchestration scenarios passed")
