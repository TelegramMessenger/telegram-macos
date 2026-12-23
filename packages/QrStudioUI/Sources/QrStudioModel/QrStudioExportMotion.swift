import Foundation

package let qrStudioPhaseGroupCount = 6

package enum QrStudioExportMotion {
    package static let fps: Int = 30

    package static func frameStep(frameDuration: Double) -> Int {
        frameDuration > 0.0 ? max(1, Int((1.0 / frameDuration / Double(self.fps)).rounded())) : 1
    }
}
