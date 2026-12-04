import AppKit
import TGUIKit
import TelegramTheme
import InputDataUI
import LoomCore
import LoomCompiler
import LoomTelegram

enum NavBench {
    static let page = """
    title "PeerInfo.Members"
    meta done = "Navigation.Edit"
    state rows = ["Alpha", "Bravo", "Charlie", "Delta", "Echo", "Foxtrot", "Golf", "Hotel", "India", "Juliet", "Kilo", "Lima"]

    on done() { }

    Screen {
        SectionGap()
        Card {
            for r, i in rows {
                if i > 0 { RowSeparator() }
                Row(id: r) { RowTitle(text: r); Spacer() }
            }
        }
    }
    """

    static func run(count: Int) {
        Bootstrap.install()
        _ = LabLoom.environment
        let binary = try! LoomCompiler.compile(page, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app).encoded()
        let window = PerfSide.window(NSMakeSize(500, 600), index: 0)
        let root = BenchRoot()
        let navigation = NavigationViewController(root, window)
        navigation._frameRect = NSRect(origin: .zero, size: NSMakeSize(500, 600))
        navigation.loadViewIfNeeded(window.contentView!.bounds)
        navigation.view.frame = window.contentView!.bounds
        window.contentView!.addSubview(navigation.view)
        Measure.pump(0.5)
        var pushes: [Sample] = []
        var pops: [Sample] = []
        for i in 0..<(count + 3) { autoreleasepool {
            let screen = try! LoomScreenController(.binary(binary), environment: LabLoom.environment)
            let (push, _) = Sample.take {
                navigation.push(screen, false)
                return Measure.spin(until: { screen.isLoaded() && screen.view.window != nil && screen.loomView?.hasPendingUpdate != true })
            }
            Measure.pump(0.1)
            let (pop, _) = Sample.take {
                navigation.back(animated: false)
                return Measure.spin(until: { screen.view.window == nil })
            }
            Measure.pump(0.1)
            if i >= 3 {
                pushes.append(push)
                pops.append(pop)
            }
        } }
        if ProcessInfo.processInfo.environment["SCREENLAB_PAUSE_AFTER"] != nil { kill(getpid(), SIGSTOP) }
        func median(_ xs: [Double]) -> Double { xs.sorted()[xs.count / 2] }
        print(String(format: "navbench push: %.2f M instructions, %.2f ms main (median of %d)", median(pushes.map(\.instructions)), median(pushes.map(\.main)), pushes.count))
        print(String(format: "navbench pop: %.2f M instructions, %.2f ms main (median of %d)", median(pops.map(\.instructions)), median(pops.map(\.main)), pops.count))
    }
}

final class BenchRoot: GenericViewController<View> {
    override func viewDidLoad() {
        super.viewDidLoad()
        genericView.backgroundColor = theme.colors.listBackground
        readyOnce()
    }
}
