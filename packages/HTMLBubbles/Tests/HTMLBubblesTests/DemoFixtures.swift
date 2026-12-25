import Foundation
import SwiftSignalKit
import TelegramCore
@testable import HTMLBubbles

enum DemoFixtures {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")

    static func install() {
        HTMLDemoCatalog.fixturesRoot = root
    }

    final class Weak<Value: AnyObject> {
        weak var value: Value?
        init(_ value: Value) { self.value = value }
    }

    static func states(_ contents: HTMLDemoChatContents) -> [HTMLBubbleState] {
        var states: [HTMLBubbleState] = []
        let disposable = contents.historyView.start(next: { view, _ in
            states = view.entries.compactMap { entry in
                entry.message.attributes.compactMap { ($0 as? HTMLMessageAttribute)?.state }.first
            }
        })
        disposable.dispose()
        return states
    }
}
