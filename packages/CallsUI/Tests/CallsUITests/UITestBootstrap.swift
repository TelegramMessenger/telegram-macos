#if canImport(AppKit)
import AppKit
import LoomAppKit
#endif
import ColorPalette
import Colors
import Foundation
import LoomApp
import LoomUI
import TelegramTheme
import ThemeSettings
import ThemeTestSupport
import UITestSupport
import XCTest

extension XCTestCase {
    func wait(line: UInt = #line, until isDone: () -> Bool) throws {
        let end = Date().addingTimeInterval(15)
        while !isDone(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try XCTUnwrap(isDone() ? true : nil, "nothing happened", line: line)
    }
}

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
        let telegramTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }
}
