import AppKit
import TGUIKit
import Localization
import TelegramTheme
import TelegramUtils
import InputDataUI
import LoomCore
import LoomCompiler
import LoomTelegram

enum NavChromeScene {
    static let size = NSMakeSize(500, 400)

    static let barButtons = ScreenScene(
        name: "barbuttons",
        summary: "E-201 several right bar buttons: legacy EditableViewController with the search icon inserted before Edit (S-447/S-448) vs a Loom page with meta barButtons; normal, editing (Done), hidden (search hidden), disabled (Edit disabled)",
        variants: ["normal", "editing", "hidden", "disabled"],
        windowSize: size,
        legacy: legacyBar,
        loom: loomBar,
        prepare: { _ = barBinary; LabAccount.open() }
    )

    static let sections = ScreenScene(
        name: "sections",
        summary: "E-200 nav-bar segments with hosted child controllers: a Loom page with meta sections (the ui.sections bar) and two children; first, second (update selects the second section)",
        variants: ["first", "second"],
        windowSize: size,
        loom: loomSections,
        prepare: { _ = sectionsBinary }
    )

    static func compile(_ source: String) -> Data {
        try! LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app).encoded()
    }

    static let barBinary = compile(barPage)
    static let sectionsBinary = compile(sectionsPage)

    private final class LegacyEditable: EditableViewController<View, LabAccountContext> {
        let variant: String
        weak var searchButton: ImageButton?

        init(_ context: LabAccountContext, variant: String) {
            self.variant = variant
            super.init(context)
        }

        override var defaultBarTitle: String { L.peerInfo.members }
        override var normalString: String { L.navigation.edit }
        override var doneString: String { L.navigation.done }

        override func loadView() {
            super.loadView()
            let search = stackedBar.insertButton(at: 0, image: theme.icons.chatSearch, handler: {})
            search.setAccessibilityLabel(L.voiceOver.commonSearch)
            searchButton = search
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            genericView.backgroundColor = theme.colors.listBackground
            readyOnce()
        }

        func applyVariant() {
            switch variant {
            case "editing": update(with: .Edit)
            case "hidden": if let searchButton { stackedBar.set(hidden: true, for: searchButton) }
            case "disabled": editButton?.isEnabled = false
            default: break
            }
        }
    }

    private static func navigation(_ page: ViewController) -> NavigationViewController {
        let navigation = NavigationViewController(BenchRoot(), nil)
        navigation._frameRect = NSRect(origin: .zero, size: size)
        page.navigationController = navigation
        DispatchQueue.main.async { [weak navigation, weak page] in
            guard let navigation, let page else { return }
            navigation.push(page, false)
            Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { [weak navigation, weak page] timer in
                guard let navigation, let page else { return timer.invalidate() }
                guard navigation.controller === page else { return }
                timer.invalidate()
                (page as? LegacyEditable)?.applyVariant()
            }
        }
        return navigation
    }

    private static func legacyBar(_ variant: String) -> ScreenSide {
        let controller = LegacyEditable(LabAccount.context!, variant: variant)
        return ScreenSide(controller: navigation(controller), content: controller, update: {})
    }

    static func barValue(_ variant: String) -> Value {
        var search: [String: Value] = ["id": .string("search"), "image": .string("icon.chatSearch"), "label": .string("VoiceOver.Common.Search")]
        var edit: [String: Value] = ["id": .string("edit"), "title": .string(variant == "editing" ? "Navigation.Done" : "Navigation.Edit")]
        if variant == "hidden" { search["hidden"] = .bool(true) }
        if variant == "disabled" { edit["enabled"] = .bool(false) }
        return .list([.record(search), .record(edit)])
    }

    static let barPage = """
    title "PeerInfo.Members"
    meta barButtons = "bar"
    meta background = "listBackground"
    state bar = []

    on barButton(id) { }

    Screen {
        Spacer().frame(height: 0)
    }
    """

    private static func loomBar(_ variant: String) -> ScreenSide {
        let screen = try! LoomScreenController(.binary(barBinary), environment: LabLoom.environment, state: ["bar": barValue(variant)])
        return ScreenSide(controller: navigation(screen), content: screen, update: {})
    }

    final class SectionChild: GenericViewController<View> {
        let index: Int
        init(_ index: Int) {
            self.index = index
            super.init()
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            genericView.backgroundColor = theme.colors.listBackground
            let block = View(frame: NSMakeRect(20 + CGFloat(index) * 60, 80 + CGFloat(index) * 40, 120, 60))
            block.backgroundColor = index == 0 ? theme.colors.accent : theme.colors.redUI
            block.layer?.cornerRadius = 10
            genericView.addSubview(block)
            readyOnce()
        }
    }

    static let sectionsPage = """
    meta sections = "tabs"
    state tabs = ["titles": ["Stats.Statistics", "Stats.Boosts"], "selected": 0, "label": "VoiceOver.Stats.Sections"]

    Screen {
        Spacer().frame(height: 0)
    }
    """

    private static func loomSections(_ variant: String) -> ScreenSide {
        let screen = try! LoomScreenController(.binary(sectionsBinary), environment: LabLoom.environment)
        screen.sectionControllers = [SectionChild(0), SectionChild(1)]
        return ScreenSide(controller: navigation(screen), content: screen, update: { [weak screen] in
            screen?.set("tabs", .record(["titles": .list([.string("Stats.Statistics"), .string("Stats.Boosts")]), "selected": .int(1), "label": .string("VoiceOver.Stats.Sections")]))
        })
    }
}
