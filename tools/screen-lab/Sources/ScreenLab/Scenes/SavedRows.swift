import AppKit
import TGUIKit
import ChatUI

enum SavedRowsScene {
    private static let size = NSMakeSize(
        ProcessInfo.processInfo.environment["SCREENLAB_HISTORY_WIDTH"].flatMap(Double.init).map { CGFloat($0) } ?? 600,
        ProcessInfo.processInfo.environment["SCREENLAB_HISTORY_HEIGHT"].flatMap(Double.init).map { CGFloat($0) } ?? 800
    )

    static let scene = ScreenScene(
        name: "savedrows",
        summary: "Saved Messages surface (peermedia.savedmessages, LoomChatRows in drawn mode, newest first) over the chat bubble corpus: legacy = every message a ChatRowItem drawn by the new surface, or with SCREENLAB_SAVED_LEGACY_DOC=<old peermedia.savedmessages.loomb> the old surface hosting every row, loom = the compact item chain with drawn rows and hosted fallback; variant = scroll-<count>[-<corpus>]: 60 steps of 45 pt down then 60 up",
        variants: ["scroll-80", "scroll-80-reply", "scroll-80-forward", "scroll-80-file", "scroll-80-voice", "scroll-80-photo", "scroll-80-video", "scroll-80-album",
                   "scroll-80-stickers", "scroll-80-map", "scroll-80-poll", "scroll-80-contact", "scroll-80-invoice", "scroll-80-giveaway", "scroll-80-todo"],
        windowSize: size,
        legacy: { side($0, compact: false) },
        loom: { side($0, compact: true) },
        prepare: ChatBubblesScene.prepare
    )

    private static var retained: [AnyObject] = []

    private static func side(_ variant: String, compact: Bool) -> ScreenSide {
        let parts = variant.split(separator: "-").map(String.init)
        let count = parts.count > 1 ? Int(parts[1]) ?? 80 : 80
        let corpus = ChatBubbleCorpus.Family.from(tokens: Set(parts))
        let environment = ProcessInfo.processInfo.environment
        let usesCompact = compact && environment["SCREENLAB_NO_COMPACT"] == nil
        guard let context = LabAccount.context,
              let source = ChatBubbleLoomBench(context: context, environment: LabLoom.environment, mode: .source, chat: LabAccount.me, members: ChatBubblesScene.members,
                                               count: count, size: size, corpus: corpus),
              let bench = ChatSavedRowsLoomBench(context: context, environment: LabLoom.environment, source: source, size: size, compact: usesCompact, legacyDocument: compact ? nil : environment["SCREENLAB_SAVED_LEGACY_DOC"].map { URL(fileURLWithPath: $0) }) else {
            fatalError("savedrows did not open")
        }
        retained.append(source)
        let host = Host(bench)
        let counts = environment["SCREENLAB_DRAWN_COUNTS"] == "1"
        return ScreenSide(controller: host, content: host, update: {
            let window = bench.view.window
            for direction in [CGFloat(1), -1] {
                for _ in 0 ..< 60 {
                    bench.scroll(by: 45 * direction)
                    window?.displayIfNeeded()
                    Measure.finishPass()
                }
            }
            if environment["SCREENLAB_SAVED_SELECT"] != nil { print("savedrows \(variant) \(usesCompact ? "compact" : "legacy") \(bench.selectionProbe())") }
            if counts { print("savedrows \(variant) \(usesCompact ? "compact" : "legacy") drawn=\(bench.drawnRows) hosted=\(bench.hostedRows) compactItems=\(bench.rows.compactItemCount)/\(bench.rows.drawnItemCount)") }
        }, ready: { bench.publishedRows > 0 })
    }

    final class Host: ViewController {
        let bench: ChatSavedRowsLoomBench

        init(_ bench: ChatSavedRowsLoomBench) {
            self.bench = bench
            super.init()
            bar = NavigationBarStyle(height: 0)
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            bench.view.frame = view.bounds
            bench.view.autoresizingMask = [.width, .height]
            view.addSubview(bench.view)
            readyOnce()
        }
    }
}
