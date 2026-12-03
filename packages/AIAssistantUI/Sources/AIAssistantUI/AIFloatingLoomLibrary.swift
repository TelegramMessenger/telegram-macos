import Foundation
import SwiftSignalKit
import LoomCore
import LoomTelegram

struct AIFloatingBubbleSnapshot: Equatable {
    var duck = false
    var deform = false
    var face = 0
    var eager = false
    var ring = false
    var live = false
    var unread = 0
    var selected = 0
    var snap = false
    var busyHold = false

    var record: Value {
        return .record([
            "duck": .bool(duck),
            "deform": .bool(deform),
            "face": .int(face),
            "eager": .bool(eager),
            "ring": .bool(ring),
            "live": .bool(live),
            "unread": .int(unread),
            "selected": .int(selected),
            "snap": .bool(snap),
            "busyHold": .bool(busyHold),
        ])
    }
}

final class AIFloatingBubbleSource {
    let snapshots = ValuePromise<AIFloatingBubbleSnapshot>(AIFloatingBubbleSnapshot(), ignoreRepeated: true)
    private(set) var snapshot = AIFloatingBubbleSnapshot()

    func update(_ change: (inout AIFloatingBubbleSnapshot) -> Void) {
        var next = snapshot
        change(&next)
        guard next != snapshot else {
            return
        }
        snapshot = next
        snapshots.set(next)
    }
}

enum AIFloatingLoomLibrary {
    static func make(source: AIFloatingBubbleSource) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.aiFloating])
        libraries.implementSource("aiFloating.bubble") { _, _, update in
            let disposable = source.snapshots.get().start(next: { snapshot in
                update(snapshot.record)
            })
            return { disposable.dispose() }
        }
        return libraries
    }
}
