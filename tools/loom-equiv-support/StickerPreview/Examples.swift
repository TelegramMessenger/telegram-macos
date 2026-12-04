import Foundation
import LoomCore
@testable import StickerPreviewFixture

func stickerPreviewExamples() -> [ScreenExample] {
    let initial = stickerPreviewInitialState(size: NSSize(width: 500, height: 500))
    let narrow = stickerPreviewInitialState(size: NSSize(width: 280.5, height: 347.5))
    let afterManyDrags = initial.merging(["preview": .int(125)]) { _, revision in revision }
    let released = initial.merging(["released": .bool(true)]) { _, value in value }

    return [
        ScreenExample(name: "No native preview", events: ["appear": [], "previewDragged": [.null]]),
        ScreenExample(name: "Initial preview and unchanged hit", state: initial,
                      events: ["appear": [], "previewDragged": [.int(0)], "previewReleased": [.bool(true)]]),
        ScreenExample(name: "First changed hit in a narrow window", state: narrow,
                      events: ["appear": [], "previewDragged": [.int(1)], "previewReleased": [.bool(false)]]),
        ScreenExample(name: "Missing hit after many drags", state: afterManyDrags,
                      events: ["previewDragged": [.null]]),
        ScreenExample(name: "New hit after many drags", state: afterManyDrags,
                      events: ["previewDragged": [.int(126)]]),
        ScreenExample(name: "Events after release", state: released,
                      events: ["previewDragged": [.int(1)], "previewReleased": [.bool(true)]]),
    ]
}
