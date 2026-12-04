import Foundation
@testable import ImageCanvasFixture
import LoomCore
import LoomTelegram

func imageCanvasExamples() -> [ScreenExample] {
    let samples: [(UInt32, CGFloat)] = [
        (0x000000, 1), (0x808080, 1), (0xffffff, 1), (0xff453a, 1),
        (0xff8a00, 1), (0xffd60a, 1), (0x34c759, 1), (0x63e6e2, 1),
        (0x0a84ff, 1), (0xbf5af2, 1), (0xff0080, 0.25),
    ]
    return [ScreenExample(name: "initial") { _ in
        let libraries = LoomLibraries([LoomTelegramLibraries.imageCanvas])
        libraries.implementSource("imageCanvas.state") { _, _, _ in {} }
        return libraries
    }] + samples.map { rgb, alpha in
        ScreenExample(name: String(format: "%06X", rgb)) { _ in
            let libraries = LoomLibraries([LoomTelegramLibraries.imageCanvas])
            libraries.implementSource("imageCanvas.state") { _, _, update in
                update(canvasColorRecord(EditImageCanvasColor(rgb: rgb, alpha: alpha)))
                return {}
            }
            return libraries
        }
    }
}
