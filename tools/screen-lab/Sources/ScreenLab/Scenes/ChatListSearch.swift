import AppKit
import ChatListUI
import InputDataUI
import Postbox
import TelegramCore
import TGUIKit

enum ChatListSearchScene {
    static let size = NSSize(width: 400, height: 700)
    static let peers = ChatListLoomBench.sampleUsers(48)

    static func checkLifecycle() -> Bool {
        Bootstrap.install()
        if !ChatListUIHooks.isInstalled { ChatListUIHooks.install(.placeholder) }
        LabAccount.seed(peers)
        LabAccount.open()
        let window = PerfSide.window(size, index: 0)
        let context = LabAccount.context!
        var failures: [String] = []
        if let failure = ChatListLoomBench.backgroundTeardownFailure(context: context, environment: LabLoom.environment, peers: peers, size: size) {
            failures.append("Archive background teardown: " + failure)
        }
        for index in 0..<8 {
            var released: (() -> Bool)?
            autoreleasepool {
                guard let bench = ChatListSearchBench(context: context, environment: LabLoom.environment, size: size) else {
                    failures.append("cycle \(index): search host missing")
                    return
                }
                let view = bench.controller.view
                view.frame = window.contentView!.bounds
                window.contentView!.addSubview(view)
                released = bench.teardownCheck()
                failures += bench.lifecycleChecks(peer: peers[0]).map { "cycle \(index): " + $0 }
                view.removeFromSuperview()
            }
            Measure.pump(0.05)
            if released?() == false { failures.append("cycle \(index): search controller, results host, view or runtime retained") }
        }
        failures.forEach { print($0) }
        print("chatlistsearch checks: \(failures.count) failures across Archive background teardown and 8 search cycles")
        return failures.isEmpty
    }
}
