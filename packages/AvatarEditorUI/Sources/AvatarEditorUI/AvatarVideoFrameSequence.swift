struct AvatarVideoTime: Equatable {
    let ticks: Int64
    let timescale: Int32
}

struct AvatarVideoFrameSequence {
    let startFrame: Int32
    let endFrame: Int32
    let sourceFps: Int32
    let outputFps: Int32
    private(set) var index: Int64 = 0

    init?(startFrame: Int32, endFrame: Int32, fps: Int) {
        guard startFrame >= 0, endFrame > startFrame, fps > 0, fps <= Int(Int32.max) else { return nil }
        self.startFrame = startFrame
        self.endFrame = endFrame
        self.sourceFps = Int32(fps)
        self.outputFps = Int32(min(30, fps))
    }

    var duration: AvatarVideoTime {
        AvatarVideoTime(ticks: Int64(self.endFrame) - Int64(self.startFrame), timescale: self.sourceFps)
    }

    mutating func next() -> (frame: Int32, time: AvatarVideoTime, progress: Float)? {
        let offset = self.index * Int64(self.sourceFps) / Int64(self.outputFps)
        let count = Int64(self.endFrame) - Int64(self.startFrame)
        guard offset < count else { return nil }
        let time = AvatarVideoTime(ticks: self.index, timescale: self.outputFps)
        self.index += 1
        let progress = min(1, Double(self.index) * Double(self.sourceFps) / (Double(self.outputFps) * Double(count)))
        return (Int32(Int64(self.startFrame) + offset), time, Float(progress))
    }
}
