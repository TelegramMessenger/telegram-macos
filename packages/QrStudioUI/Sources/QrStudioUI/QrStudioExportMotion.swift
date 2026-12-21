
let qrStudioPhaseGroupCount = 6

enum QrStudioExportMotion {
    static let loop: Double = 5.0
    static let fps: Int = 30

    static func loopCycles(period: Double) -> Int {
        period > 0.0 ? max(1, Int((self.loop / period).rounded())) : 1
    }

    static func frameIndex(frameCount: Int, period: Double, phase: Double, at t: Double) -> Int {
        guard frameCount > 1, period > 0.0 else { return 0 }
        var position = (t.truncatingRemainder(dividingBy: self.loop) / self.loop * Double(self.loopCycles(period: period)) + phase).truncatingRemainder(dividingBy: 1.0)
        if position < 0.0 { position += 1.0 }
        if abs(position - 1.0) < 1e-9 { position = 0.0 }
        return min(frameCount - 1, Int(position * Double(frameCount)))
    }

    static func frameStep(frameDuration: Double) -> Int {
        frameDuration > 0.0 ? max(1, Int((1.0 / frameDuration / Double(self.fps)).rounded())) : 1
    }

    static func phase(hash: Double) -> Double {
        Double(qrStudioPhaseGroup(hash: hash)) / Double(qrStudioPhaseGroupCount)
    }
}
