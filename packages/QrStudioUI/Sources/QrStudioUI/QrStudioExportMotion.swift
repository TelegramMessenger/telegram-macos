import Foundation

let qrStudioPhaseGroupCount = 6

enum QrStudioExportMotion {
    static let fps: Int = 30

    static func frameStep(frameDuration: Double) -> Int {
        frameDuration > 0.0 ? max(1, Int((1.0 / frameDuration / Double(self.fps)).rounded())) : 1
    }
}
