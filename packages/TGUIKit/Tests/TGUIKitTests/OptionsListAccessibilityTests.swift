import XCTest
import AppKit
@testable import TGUIKit
@testable import LoomNative

final class OptionsListAccessibilityTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    private func image() -> CGImage {
        let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }

    func testEachOptionReadsItsTitleWithItsText() {
        let font = NSFont.systemFont(ofSize: 13)
        let options = [("Reliable", "Receive guaranteed commissions."), ("Simple", "Choose a mini app below.")].map { title, text in
            OptionsListView.Option(image: image(), header: TextViewLayout(NSAttributedString(string: title, attributes: [.font: font])), text: TextViewLayout(NSAttributedString(string: text, attributes: [.font: font])), width: 300)
        }
        let list = OptionsListView(frame: NSMakeRect(0, 0, 300, 200))
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 300, 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView?.addSubview(list)
        list.update(options: options)

        let views = list.subviews
        XCTAssertEqual(views.count, 2)
        XCTAssertTrue(views.allSatisfy { $0.isAccessibilityElement() })
        XCTAssertEqual(views.map { $0.accessibilityRole() }, [.staticText, .staticText])
        XCTAssertEqual(views.map { $0.accessibilityLabel() }, ["Reliable", "Simple"])
        XCTAssertEqual(views.map { $0.accessibilityValue() as? String }, ["Receive guaranteed commissions.", "Choose a mini app below."])
        XCTAssertEqual(views.first?.accessibilityChildren()?.count, 0)
    }
}
