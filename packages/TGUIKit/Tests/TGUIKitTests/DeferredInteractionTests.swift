import Cocoa
import XCTest
import SwiftSignalKit
import Darwin
@testable import TGUIKit
@testable import LoomNative

private final class DeferredMenuTextView: TextView {
    override func mouseInside() -> Bool { true }
}

final class DeferredInteractionTests: XCTestCase {
    override func setUp() { TGUIKitTestBootstrap.install() }

    func holder(_ object: Any, _ name: String) -> Disposable? {
        var mirror: Mirror? = Mirror(reflecting: object)
        while let current = mirror {
            if let value = current.children.first(where: { $0.label == name })?.value {
                return value as? Disposable
            }
            mirror = current.superclassMirror
        }
        return nil
    }

    private func event() -> NSEvent {
        NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 5, y: 5), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 0)!
    }

    func testIdleTextAndResetDoNotAllocateMenuState() {
        let view = TextView()
        XCTAssertNil(holder(view, "menuDisposable"))
        view.update(TextViewReuseTests().layout())
        XCTAssertTrue(view.resetForContentChange())
        XCTAssertNil(holder(view, "menuDisposable"))
    }

    func testTextMenuReplacementResetAndDeinitCancelPendingRequests() throws {
        for customMenu in [false, true] {
            var starts = 0, cancellations = 0
            weak var released: TextView?
            autoreleasepool {
                let view = DeferredMenuTextView()
                released = view
                let layout = TextViewReuseTests().layout(link: true)
                layout.alwaysStaticItems = false
                if customMenu {
                    layout.interactions.menuItems = { _ in
                        Signal { _ in
                            starts += 1
                            return ActionDisposable { cancellations += 1 }
                        }
                    }
                } else {
                    layout.interactions.topWindow = {
                        Signal { _ in
                            starts += 1
                            return ActionDisposable { cancellations += 1 }
                        }
                    }
                }
                view.update(layout)
                view.rightMouseDown(with: event())
                let first = holder(view, "menuDisposable")
                XCTAssertNotNil(first)
                XCTAssertEqual(starts, 1)
                XCTAssertEqual(cancellations, 0)
                view.rightMouseDown(with: event())
                XCTAssertTrue(holder(view, "menuDisposable") === first)
                XCTAssertEqual(starts, 2)
                XCTAssertEqual(cancellations, 1)
                XCTAssertTrue(view.resetForContentChange())
                XCTAssertEqual(cancellations, 2)
                view.update(layout)
                view.rightMouseDown(with: event())
                XCTAssertTrue(holder(view, "menuDisposable") === first)
                XCTAssertEqual(starts, 3)
            }
            XCTAssertNil(released)
            XCTAssertEqual(cancellations, 3)
        }
    }

    func testConstructionBenchmark() throws {
        guard let variant = ProcessInfo.processInfo.environment["DEFERRED_INTERACTION_BENCHMARK"] else { throw XCTSkip("Opt-in deferred interaction benchmark") }
        var samples: [String: [Double]] = [:]
        let cases: [(String, () -> NSView)] = [("text", { TextView() })]
        for (_, make) in cases { for _ in 0..<100 { autoreleasepool { withExtendedLifetime(make()) {} } } }
        for batch in 0..<9 {
            for (name, make) in batch % 2 == 0 ? cases : cases.reversed() {
                let start = CACurrentMediaTime()
                autoreleasepool { for _ in 0..<3000 { withExtendedLifetime(make()) {} } }
                samples[name, default: []].append((CACurrentMediaTime() - start) * 1e6 / 3000)
            }
        }
        var allocations: [String: [String: Int]] = [:]
        for (name, make) in cases {
            let view = make()
            let holders = [holder(view, "menuDisposable"), holder(view, "longDisposable")].compactMap { $0 }
            allocations[name] = ["view_bytes": malloc_size(Unmanaged.passUnretained(view).toOpaque()), "holder_bytes": holders.reduce(0) { $0 + malloc_size(Unmanaged.passUnretained($1 as AnyObject).toOpaque()) }, "holder_count": holders.count]
        }
        try JSONSerialization.data(withJSONObject: ["variant": variant, "microseconds_per_operation": samples, "allocations": allocations], options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: "/tmp/deferred-interaction-\(variant).json"))
    }
}
