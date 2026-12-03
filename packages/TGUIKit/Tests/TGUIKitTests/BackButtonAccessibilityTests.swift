import XCTest
import LoomUI
import AppKit
@testable import TGUIKit
@testable import LoomNative

final class BackButtonAccessibilityTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    func testBackButtonNamesThePreviousScreen() throws {
        let window = Window(contentRect: NSMakeRect(0, 0, 400, 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = View(frame: NSMakeRect(0, 0, 400, 100))
        let root = TitledController()
        root.title = "Privacy and Security"
        let child = TitledController()
        child.title = "Messages"
        let navigation = NavigationViewController(root, window)
        navigation.cleanupAfterDeinit = false
        navigation.stack = [root, child]
        child.navigationController = navigation
        let bar = BackNavigationBar(child)
        bar.frame = NSMakeRect(0, 0, 100, 50)
        window.contentView?.addSubview(bar)
        bar.layout()
        XCTAssertEqual(bar.button.accessibilityLabel(), String(format: localizedString("VoiceOver.Common.BackTo"), "Privacy and Security"))
        navigation.stack = [child]
        bar.layout()
        XCTAssertEqual(bar.button.accessibilityLabel(), localizedString("VoiceOver.Common.Back"))
    }
}

private final class TitledController: ViewController {
    var title: String = ""

    override var enableBack: Bool {
        return true
    }

    override var defaultBarTitle: String {
        return title
    }

    override func backSettings() -> (String, CGImage?) {
        return (localizedString("Navigation.back"), nil)
    }
}

final class NavigationReadingOrderTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    func testNavigationBarIsReadBeforeTheScreenContent() {
        let window = Window(contentRect: NSMakeRect(0, 0, 400, 300), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let container = NavigationViewController.ControllerContainer(frame: NSMakeRect(0, 0, 400, 300))
        window.contentView = container
        let list = NSScrollView(frame: NSMakeRect(0, 50, 400, 250))
        list.setAccessibilityLabel("List")
        container.contentView.frame = container.bounds
        container.contentView.addSubview(list)
        let back = Control(frame: NSMakeRect(10, 5, 40, 40))
        back.setAccessibilityLabel("Back")
        container.navigationBar.frame = NSMakeRect(0, 0, 400, 50)
        container.navigationBar.addSubview(back)

        func flatten(_ children: [Any]?) -> [AnyObject] {
            return (children ?? []).flatMap { child -> [AnyObject] in
                let object = child as AnyObject
                if object === back || object === list {
                    return [object]
                }
                return flatten((child as? NSAccessibilityProtocol)?.accessibilityChildren())
            }
        }
        let order = flatten(container.accessibilityChildren())
        XCTAssertEqual(order.count, 2)
        XCTAssertTrue(order.first === back)
    }

    func testBarReadsBackBeforeTheTitle() {
        let bar = NavigationBarView(frame: NSMakeRect(0, 0, 400, 50))
        let back = BarView(frame: NSMakeRect(0, 0, 40, 50))
        back.setAccessibilityLabel("Back")
        let title = BarView(frame: NSMakeRect(0, 0, 200, 50))
        title.setAccessibilityLabel("Title")
        let more = BarView(frame: NSMakeRect(0, 0, 40, 50))
        more.setAccessibilityLabel("More")
        bar.switchRightView(more, animation: .none)
        bar.switchLeftView(back, animation: .none)
        bar.switchCenterView(title, animation: .none)
        let labels = (bar.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityProtocol)?.accessibilityLabel() }
        XCTAssertEqual(labels, ["Back", "Title", "More"])
    }

    func testStackedBarReadsButtonsInTheirLayoutOrder() {
        let controller = ViewController(frame: NSMakeRect(0, 0, 400, 300))
        let bar = StackedBarView(controller: controller)
        let more = bar.addButton(text: "More")
        more.setAccessibilityLabel("More")
        let search = bar.insertButton(at: 0, text: "Search")
        search.setAccessibilityLabel("Search")
        let labels = (bar.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityProtocol)?.accessibilityLabel() }
        XCTAssertEqual(Array(labels.prefix(2)), ["Search", "More"])
    }
}

final class SplitReadingOrderTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    func testPanesAreReadInTheirSplitOrder() {
        let split = LoomSplitView(frame: NSMakeRect(0, 0, 900, 600))
        let sidebar = LabeledPaneController("Sidebar")
        let content = LabeledPaneController("Content")
        split.addController(controller: sidebar, proportion: SplitProportion(min: 300, max: 300))
        split.addController(controller: content, proportion: SplitProportion(min: 600, max: 600))
        sidebar.view.frame = NSMakeRect(8, 0, 300, 600)
        content.view.frame = NSMakeRect(0, 0, 900, 600)
        sidebar.view.superview?.addSubview(sidebar.view, positioned: .above, relativeTo: content.view)

        func labels(_ children: [Any]?) -> [String] {
            return (children ?? []).flatMap { child -> [String] in
                guard let element = child as? NSAccessibilityProtocol else { return [] }
                if let label = element.accessibilityLabel(), ["Sidebar", "Content"].contains(label) {
                    return [label]
                }
                return labels(element.accessibilityChildren())
            }
        }
        XCTAssertEqual(labels(split.accessibilityChildren()), ["Sidebar", "Content"])
    }
}

private final class LabeledPaneController: ViewController {
    private let name: String

    init(_ name: String) {
        self.name = name
        super.init()
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let control = Control(frame: NSMakeRect(10, 10, 40, 40))
        control.setAccessibilityLabel(name)
        view.addSubview(control)
    }
}
