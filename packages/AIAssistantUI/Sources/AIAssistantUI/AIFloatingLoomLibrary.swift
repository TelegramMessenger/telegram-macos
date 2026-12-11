import Foundation
import SwiftSignalKit
import LoomCore
import LoomTelegram

struct AIFloatingBubbleSnapshot: Equatable {
    struct FaceInputs: Equatable {
        var duck = false
        var eagerness = 0
        var hasAvatar = false
        var busy = false
        var finishing = false
        var hasBusyIndicator = false
        var animated = true

        var record: Value {
            return .record([
                "duck": .bool(duck),
                "eagerness": .int(eagerness),
                "hasAvatar": .bool(hasAvatar),
                "busy": .bool(busy),
                "finishing": .bool(finishing),
                "hasBusyIndicator": .bool(hasBusyIndicator),
                "animated": .bool(animated),
            ])
        }
    }

    struct RingInputs: Equatable {
        var duck = false
        var busy = false
        var hasBusyIndicator = false
        var live = false

        var record: Value {
            return .record([
                "duck": .bool(duck),
                "busy": .bool(busy),
                "hasBusyIndicator": .bool(hasBusyIndicator),
                "live": .bool(live),
            ])
        }
    }

    var duck = false
    var deform = false
    var faceInputs = FaceInputs()
    var eagerness = 0
    var ringInputs = RingInputs()
    var live = false
    var unread = 0
    var selected = 0
    var busyHold = false

    var record: Value {
        return .record([
            "duck": .bool(duck),
            "deform": .bool(deform),
            "faceInputs": faceInputs.record,
            "eagerness": .int(eagerness),
            "ringInputs": ringInputs.record,
            "live": .bool(live),
            "unread": .int(unread),
            "selected": .int(selected),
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
