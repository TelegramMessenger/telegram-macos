import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomTelegram
@testable import LoomTools
@testable import LoomUI
import XCTest

typealias TestWindow = LoomViewWindow
typealias TestHostView = LoomHostView
typealias TestMouse = LoomEventKind
typealias TestModifiers = LoomModifierFlags

protocol TestControl: LoomNativeControl {
    var view: TestHostView { get }
}

extension TestControl {
    var mountHost: LoomHost { view }
}

extension LoomEventKind {
    static let leftMouseDown = LoomEventKind.primaryDown
    static let leftMouseUp = LoomEventKind.primaryUp
    static let rightMouseDown = LoomEventKind.secondaryDown
    static let rightMouseUp = LoomEventKind.secondaryUp
}

final class HostEvent: LoomInputEvent {
    let eventKind: LoomEventKind
    let eventWindow: LoomHostWindow?
    let eventPhase: LoomEventPhase = [], eventMomentum: LoomEventPhase = []
    let eventModifiers: LoomModifierFlags
    let rawScrollDelta: (x: Double, y: Double, count: Int) = (0, 0, 0)
    let timestamp = 0.0
    let locationInWindow: CGPoint
    let eventNumber: Int, clickCount = 1
    let deltaX: CGFloat = 0, deltaY: CGFloat = 0, scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0
    let hasPreciseScrollingDeltas = false, isDirectionInvertedFromDevice = false, isARepeat = false
    let magnification: CGFloat = 0, rotation: Float = 0
    let keyCode: UInt16
    let characters: String?
    var charactersIgnoringModifiers: String? { characters }

    init(_ kind: LoomEventKind, in window: TestWindow, at point: CGPoint = .zero, number: Int = 0, key: UInt16 = 0, characters: String? = nil, modifiers: LoomModifierFlags = []) {
        (eventKind, eventWindow, locationInWindow, eventNumber) = (kind, window, point, number)
        (keyCode, self.characters, eventModifiers) = (key, characters, modifiers)
    }
}

extension LoomCompilation {
    static func useInProcessCompiler() { useCompiler { _ in nil } }
}

#if !canImport(ObjectiveC)
func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
#endif

func makeTestWindow(showing view: TestHostView) -> TestWindow {
    let window = LoomViewWindow(size: view.frame.size)
    window.root.addSubview(view)
    return window
}

func closeTestWindow(_ window: TestWindow, detach: Bool = false) {
    if detach { window.root.subviews.forEach { $0.removeFromSuperview() } }
    window.isVisible = false
}

func makeNativeInputContext() -> LoomUIContext {
    LoomUIContext(theme: .light, localize: { $0 }, nativeControls: [.textField])
}

func mountTestView(_ view: LoomView, windows: inout [TestWindow]) -> LoomView {
    windows.append(makeTestWindow(showing: view))
    view.updateNow()
    return view
}

func makeButtonTestView(_ source: String, windows: inout [TestWindow], size: CGSize = CGSize(width: 240, height: 120),
                        theme: LoomTheme = .light, prelude: String? = LoomPrelude.telegram) throws -> LoomView {
    let document = try LoomCompiler.compile(source, prelude: prelude)
    let view = LoomView(document: try Document(data: document.encoded()), theme: theme, frame: CGRect(origin: .zero, size: size))
    return mountTestView(view, windows: &windows)
}

func sendClick(_ view: LoomView, _ point: CGPoint) { view.click(at: point) }

class WindowTestCase: XCTestCase {
    var windows: [TestWindow] = []

    func mountWindow(_ view: LoomView) { windows.append(makeTestWindow(showing: view)) }

    func closeLastTestWindow() { closeTestWindow(windows.removeLast()) }

    func closeTestWindows(detach: Bool = false) {
        windows.forEach { closeTestWindow($0, detach: detach) }
        windows = []
    }

    override func tearDown() {
        closeTestWindows()
        super.tearDown()
    }
}

extension XCTestCase {
    func element(_ view: LoomView, _ match: (Element) -> Bool) -> Element? {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, match($0) { found = $0 } }
        return found
    }
}

extension MenuPresenterTests {
    func host() -> (TestWindow, TestHostView) {
        let view = LoomHostView(frame: CGRect(x: 0, y: 0, width: 500, height: 400))
        return (makeTestWindow(showing: view), view)
    }

    func click(_ window: TestWindow, _ kind: TestMouse = .rightMouseDown, at point: CGPoint = CGPoint(x: 100, y: 100), eventNumber: Int = 0, modifiers: TestModifiers = []) -> HostEvent {
        HostEvent(kind, in: window, at: point, number: eventNumber, modifiers: modifiers)
    }

    func key(_ code: UInt16, _ characters: String = "", flags: TestModifiers = [], window: TestWindow) -> HostEvent {
        HostEvent(.keyDown, in: window, key: code, characters: characters, modifiers: flags)
    }

    func pump(until done: () -> Bool, timeout: Double = 10) {
        let end = Date().addingTimeInterval(timeout)
        while !done() && Date() < end {
            LoomHostMotion.advance(to: LoomHostMotion.now())
            _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
    }
}
