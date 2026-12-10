
private extension IsolatedVideoSource {
    static func open(path: String, isCancelled: @escaping () -> Bool, completion: @escaping (IsolatedVideoSource?) -> Void) {
        fatalError("finished-cache display unexpectedly requested a decoder")
    }
}

private extension MediaLabWebMRenderer {
    func nextQueuedFrame() -> RenderedFrame? {
        if !ended { refill() }
        return stateValue?.with { state in
            guard let state, !state.cancelled, !state.frames.isEmpty else { return nil }
            return state.takeFirst()
        }
    }
}

func runMediaLabFrameCacheMemory(path: String) -> Never {
    Thread.detachNewThread {
        do {
            try mediaLabFrameCacheMemory(path: path)
            exit(0)
        } catch {
            fatalError(String(describing: error))
        }
    }
    dispatchMain()
}

private func mediaLabFrameCacheMemory(path: String) throws {
    let args = CommandLine.arguments
    guard args.count == 4, ["prepare", "playback", "display", "export", "duplicate"].contains(args[1]),
          ["grid", "emoji"].contains(args[3]) else {
        fatalError("Usage: RendererTest prepare|playback|display|export|duplicate DIRECTORY grid|emoji")
    }
    let directory = URL(fileURLWithPath: args[2])
    let emoji = args[3] == "emoji"
    let count = emoji ? 20 : 30
    let frames = 24
    let files = FileManager.default
    MediaLabWebMRuntime.cacheID = "frame-memory-" + args[3]
    LottieData.directoryOverride = directory.path + "/"
    defer { LottieData.directoryOverride = nil }

    func animation(_ track: Int) -> LottieAnimation {
        let side = CGFloat(emoji ? 36 : 96)
        return LottieAnimation(size: CGSize(width: side, height: side),
                               key: .init(id: MediaLabWebMRuntime.cacheID + "-track-" + String(track)),
                               compressed: Data(path.utf8), runOnQueue: MediaLabWebMRuntime.animationQueue)
    }

    func reference(_ frame: Int) -> URL {
        directory.appendingPathComponent("pixels-" + args[3] + "-" + String(frame))
    }

    func heapBytes() -> Int {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return stats.size_in_use
    }

    if args[1] == "prepare" {
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let first = animation(0)
        let cache = LottieFileSupplyment(first, bufferSize: first.bufferSize, queue: Queue())
        precondition(!cache.isFinished, "use a fresh fixture directory")
        let source = try MediaLabWebMRenderer(path: path, isolated: false, emoji: emoji, track: 0)
        var previous: RenderedFrame?
        for index in 0 ..< frames {
            let number = Int32(index)
            guard let frame = source.container.render(at: number, frames: [], previousFrame: previous),
                  let pixels = frame.data, pixels.count == first.bufferSize else { fatalError("missing source frame") }
            try pixels.write(to: reference(index))
            source.container.cacheFrame(previous, frame)
            previous = frame
        }
        cache.initialize(fps: Int32(source.container.fps), startFrame: 0, endFrame: Int32(frames))
        source.container.markFinished()
        precondition(cache.endFrame == Int32(frames) && cache.isFinished)
        for track in 1 ..< count {
            let copy = animation(track)
            for file in [LottieData.mapPath, LottieData.dataPath] {
                try files.copyItem(atPath: file(first, first.bufferSize), toPath: file(copy, copy.bufferSize))
            }
        }
        let repeated = animation(count)
        let duplicate = LottieFileSupplyment(repeated, bufferSize: repeated.bufferSize, queue: Queue())
        duplicate.initialize(fps: 30, startFrame: 0, endFrame: 3)
        for (index, original) in [0, 0, frames - 1].enumerated() {
            duplicate.addFrame(nil, (try Data(contentsOf: reference(original)), Int32(index)))
        }
        duplicate.markFinished()
        precondition(duplicate.endFrame == 3 && duplicate.isFinished)
        print("prepared \(count) finished caches from \(frames) decoded frames")
        return
    }

    let expected = try (0 ..< frames).map { try Data(contentsOf: reference($0)) }
    let baseline = heapBytes()
    for cycle in 1 ... 2 {
        let opened = try autoreleasepool { () throws -> Int in
            if args[1] == "duplicate" {
                let repeated = animation(count)
                let readers = (0 ..< count).map { _ in LottieFileSupplyment(repeated, bufferSize: repeated.bufferSize, queue: Queue()) }
                for _ in 0 ..< frames {
                    for reader in readers {
                        guard case let .decoded(first) = reader.readFrame(previous: nil, frame: 0, previousFrame: nil),
                              first == expected[0],
                              case .sameAsPrevious = reader.readFrame(previous: first, frame: 1, previousFrame: 0),
                              case let .decoded(changed) = reader.readFrame(previous: first, frame: 2, previousFrame: 1),
                              changed == expected[frames - 1],
                              reader.readFrame(previous: nil, frame: 0) == first,
                              case .sameAsPrevious = reader.readFrame(previous: first, frame: 1, previousFrame: 0),
                              reader.readFrame(previous: nil, frame: frames + 1) == nil,
                              case let .decoded(afterMiss) = reader.readFrame(previous: first, frame: 1, previousFrame: 0),
                              afterMiss == first else { fatalError("duplicate frame or fallback differs") }
                    }
                }
                return withExtendedLifetime(readers) { heapBytes() }
            }
            let queued = args[1] == "playback"
            let readers = try (0 ..< count).map {
                try MediaLabWebMRenderer(path: path, isolated: args[1] != "export", emoji: emoji, track: $0)
            }
            var displayed = [RenderedFrame?](repeating: nil, count: count)
            var playbackBytes = 0
            for index in 0 ..< frames {
                for (track, reader) in readers.enumerated() {
                    try autoreleasepool {
                        let frame = queued ? reader.nextQueuedFrame() : reader.container.render(at: Int32(index), frames: [], previousFrame: displayed[track])
                        guard let cached = frame as? RenderedWebmFrame, cached.fromCache,
                              cached.frame == Int32(index), queued ? cached.data == nil : cached.data == expected[index],
                              let pixels = cached.image?.dataProvider?.data, pixels as Data == expected[index] else {
                            throw MediaLabFailure.message("cache pixels differ at frame \(index), track \(track)")
                        }
                        displayed[track] = cached
                    }
                }
                if queued && index == frames / 2 {
                    playbackBytes = withExtendedLifetime((readers, displayed)) { heapBytes() }
                }
            }
            return withExtendedLifetime((readers, displayed)) { queued ? playbackBytes : heapBytes() }
        }
        Thread.sleep(forTimeInterval: 0.75)
        print("cycle=\(cycle) baseline=\(baseline) open=\(opened) closed=\(heapBytes())")
    }
}
