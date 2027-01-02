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

func mountTestView(_ view: any LoomPageView, windows: inout [TestWindow]) -> any LoomPageView {
    windows.append(makeTestWindow(showing: view))
    view.updateNow()
    return view
}

func sendClick(_ view: any LoomPageView, _ point: CGPoint) { (view as! LoomView).click(at: point) }

extension WindowTestCase {
    func mountWindow(_ view: any LoomPageView) { windows.append(makeTestWindow(showing: view)) }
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
