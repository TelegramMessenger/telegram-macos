#if canImport(AppKit)
import AppKit
import LoomAppKit
#endif
import ThemeTestSupport
import UITestSupport
import Colors
import LoomCore
import LoomUI

enum UITestBootstrap {
    private static let installed: Void = {
        _ = TestStrings.loaded
        #if canImport(AppKit)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        TestImages.installSearchAndQuote()
        #else
        LoomStandardLibrary.environmentQueries["text.measure"] = { args, _ in
            let width = Double(args.first?.text.count ?? 0) * 7
            return .list([.double(width), .double(16), .int(1)])
        }
        LoomStandardLibrary.environmentQueries["text.clusters"] = { args, _ in
            let text = args.first?.text ?? ""
            let clusters: [Value] = text.enumerated().map { index, character in
                let fields: [String: Value] = ["index": .int(index), "text": .string(String(character)), "font": .string("Emoji")]
                return .record(fields)
            }
            return .list(clusters)
        }
        #endif
        TestTheme.scaledOnce
    }()

    static func install() {
        _ = installed
    }
}
