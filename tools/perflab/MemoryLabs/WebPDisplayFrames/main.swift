import AppKit
import ColorPalette
import IdentifiedEquatable
import ImageDecodeXPC

public struct LottieAnimationEntryKey: Hashable {
    let track: Int
    let mirror = false
}

private struct LottieAnimation {
    let size: CGSize
    let key: LottieAnimationEntryKey
    let backingScale = 2
}

private typealias RenderedLottieFrame = RenderedWebpFrame

private struct DeviceGraphicsContextSettings {
    static let shared = Self()
    func bytesPerRow(forWidth width: Int) -> Int { bitmapRowBytes(width: width) }
}

private struct FramePresentation {
    let contentFilter: ContentFilter
}

private final class WeakSource {
    weak var image: NSImage?
    init(_ image: NSImage?) { self.image = image }
}

private var observedSources = [WeakSource]()
private let args = CommandLine.arguments
guard args.count == 5, ["reference", "playback", "display"].contains(args[1]),
      ["identity", "monochrome"].contains(args[3]), ["still", "animated"].contains(args[4]) else {
    fatalError("Usage: WebPDisplay reference|playback|display DIRECTORY identity|monochrome still|animated")
}
private let presentation = FramePresentation(contentFilter: args[3] == "identity" ? .none : .monochrome)
private let directory = URL(fileURLWithPath: args[2])
private let durationsURL = directory.appendingPathComponent("\(args[4])-\(args[3])-durations.json")
private let data = try Data(contentsOf: directory.appendingPathComponent(args[4] + ".webp"))
private let frames = args[4] == "animated" ? 8 : 1
private let tracks = 8

private let serviceName = "org.telegram.lab.WebPDisplay.Service"
private let client = ImageDecodeClient(cachesResults: false) { NSXPCConnection(serviceName: serviceName) }

private func openDecoder() -> RemoteWebPImageDecoder {
    let done = DispatchSemaphore(value: 0)
    var decoder: RemoteWebPImageDecoder?
    let request = RemoteWebPImageDecoder.prepare(data: data, scale: 2, client: client) { outcome in
        if case let .ready(ready) = outcome { decoder = ready }
        done.signal()
    }
    withExtendedLifetime(request) { precondition(done.wait(timeout: .now() + 5) == .success) }
    guard let decoder, decoder.frameCount == (frames == 1 ? 1 : 64) else { fatalError("WebP decoder unavailable") }
    return decoder
}

private func pixels(_ image: CGImage) -> Data {
    let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return context.makeImage()!.dataProvider!.data! as Data
}

private func goldenURL(_ index: Int) -> URL {
    directory.appendingPathComponent("\(args[4])-\(args[3])-\(index).bgra")
}

private func checkpoint(_ phase: String, cycle: Int, service: pid_t) {
    var stats = malloc_statistics_t()
    malloc_zone_statistics(nil, &stats)
    let live = observedSources.filter { $0.image != nil }.count
    print("cycle=\(cycle) phase=\(phase) pid=\(getpid()) service=\(service) heap=\(stats.size_in_use) sourceImages=\(live)")
    fflush(stdout)
    if ProcessInfo.processInfo.environment["WEBP_DISPLAY_HOLD"] == "1" { _ = readLine() }
}

private func run() throws {
    if args[1] == "reference" {
        let decoder = openDecoder()
        var durations = [Double]()
        for index in 0 ..< frames {
            try autoreleasepool {
                guard let frame = decoder.frame(at: UInt(index), decodeForDisplay: true),
                      let image = frame.image?._cgImage else { fatalError("missing reference image") }
                durations.append(frame.duration)
                try pixels(presentation.contentFilter.apply(to: image)).write(to: goldenURL(index))
            }
        }
        try JSONEncoder().encode(durations).write(to: durationsURL)
        return
    }

    let display = args[1] == "display"
    let expected = display ? [] : try (0 ..< frames).map { try Data(contentsOf: goldenURL($0), options: .mappedIfSafe) }
    let durations = try JSONDecoder().decode([Double].self, from: Data(contentsOf: durationsURL))
    let connection = NSXPCConnection(serviceName: serviceName)
    connection.remoteObjectInterface = ImageDecodeLimits.interface()
    connection.resume()
    defer { connection.invalidate() }
    let signal = DispatchSemaphore(value: 0)
    guard let proxy = connection.remoteObjectProxy as? ImageDecodeServiceXPC else { fatalError("missing image service") }
    proxy.ping { sandboxed in
        precondition(sandboxed)
        signal.signal()
    }
    precondition(signal.wait(timeout: .now() + 5) == .success)
    let service = connection.processIdentifier
    for cycle in 1 ... 2 {
        observedSources.removeAll(keepingCapacity: true)
        checkpoint("baseline", cycle: cycle, service: service)
        autoreleasepool {
            let layers = display ? DispatchQueue.main.sync { (0 ..< tracks).map { _ in CALayer() } } : []
            let players = (0 ..< tracks).map { track in
                let animation = LottieAnimation(size: CGSize(width: 96, height: 96), key: LottieAnimationEntryKey(track: track))
                let renderer = WebPRenderer(animation: animation, decoder: openDecoder())
                let state = RendererState(cancelled: false, animation: animation, container: renderer, frames: [], cachedFrames: [:],
                                          currentFrame: 0, startFrame: renderer.startFrame, endFrame: renderer.endFrame)
                return (renderer, state)
            }
            for index in 0 ..< frames {
                var dequeued = [(Int, CGImage)]()
                for (track, player) in players.enumerated() {
                    let (renderer, state) = player
                    autoreleasepool {
                        guard let frame = renderer.render(at: Int32(index), frames: state.frames, previousFrame: state.previousFrame),
                              let image = frame.image, frame.frame == Int32(index), frame.duration == durations[index],
                              image.width == 512, image.height == 401,
                              display || pixels(image) == expected[index] else { fatalError("frame or duration differs") }
                        state.addFrame(frame)
                        if state.frames.count >= 4 || (display && frames == 1) {
                            let ready = state.takeFirst()
                            if display, let image = ready.image { dequeued.append((track, image)) }
                        }
                    }
                }
                if !dequeued.isEmpty {
                    DispatchQueue.main.sync {
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        for (track, image) in dequeued { layers[track].contents = image }
                        CATransaction.commit()
                        CATransaction.flush()
                    }
                }
            }
            withExtendedLifetime((players, layers)) { checkpoint("open", cycle: cycle, service: service) }
        }
        Thread.sleep(forTimeInterval: 0.5)
        checkpoint("closed", cycle: cycle, service: service)
    }
}

DispatchQueue.global(qos: .userInitiated).async {
    do { try run() } catch { fatalError(String(describing: error)) }
    exit(0)
}
dispatchMain()
