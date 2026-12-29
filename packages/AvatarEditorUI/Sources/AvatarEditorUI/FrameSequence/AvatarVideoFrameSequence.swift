import TelegramRust

struct AvatarVideoTime: Equatable {
    let ticks: Int64
    let timescale: Int32
}

func askAvatarVideo<Input, Output>(_ run: (UInt64, UnsafeRawPointer, Int, UnsafeMutableRawPointer, Int) -> UInt32, _ input: Input, _ empty: Output, id: UInt64 = 0) -> Output? {
    var input = input, output = empty
    return run(id, &input, MemoryLayout<Input>.size, &output, MemoryLayout<Output>.size) == TELEGRAM_RUST_DONE ? output : nil
}

struct AvatarVideoFrameSequence {
    private let frames: TelegramAvatarFrames
    private var index: UInt64 = 0

    init?(startFrame: Int32, endFrame: Int32, fps: Int) {
        frames = TelegramAvatarFrames(start: Int64(startFrame), end: Int64(endFrame), fps: Int64(fps))
        guard frame != nil else { return nil }
    }

    var duration: AvatarVideoTime { AvatarVideoTime(ticks: frames.end - frames.start, timescale: Int32(frames.fps)) }

    private var frame: TelegramAvatarFrame? { askAvatarVideo(telegram_avatar_video_frame, frames, TelegramAvatarFrame(), id: index) }

    mutating func next() -> (frame: Int32, time: AvatarVideoTime, progress: Float)? {
        guard let frame else { return nil }
        index += 1
        return (Int32(frame.source), AvatarVideoTime(ticks: frame.ticks, timescale: Int32(frame.timescale)), Float(frame.progress))
    }
}
