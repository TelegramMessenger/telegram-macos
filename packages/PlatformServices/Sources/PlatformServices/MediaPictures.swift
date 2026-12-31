import Foundation

final class MediaPictureCursor {
    let longestSkip: MediaTicks
    let track: MediaTimeline
    private let decoder: PlatformMediaDecoding
    private var reader: (url: URL, value: PlatformMediaPictureReader)?
    private var current: PlatformMediaPicture?
    private var upcoming: PlatformMediaPicture?
    var isCancelled: () -> Bool

    init(_ track: MediaTimeline, _ decoder: PlatformMediaDecoding, _ longestSkip: Double, _ isCancelled: @escaping () -> Bool) {
        (self.track, self.decoder, self.longestSkip, self.isCancelled) = (track, decoder, MediaTicks(edit: longestSkip), isCancelled)
    }

    func frame(at time: MediaTicks) throws -> PlatformVideoFrame? {
        guard let index = track.index(at: time) else { return nil }
        return try show(track.segments[index], at: time).frame
    }

    func change(after time: MediaTicks) throws -> MediaTicks? {
        guard let index = track.index(at: time) else { return nil }
        let segment = track.segments[index]
        _ = try show(segment, at: time)
        let next = upcoming.map { segment.span.start + (MediaTicks($0.time) - segment.source) } ?? segment.span.end
        return min(next, segment.span.end)
    }

    private func show(_ segment: MediaSegment, at time: MediaTicks) throws -> PlatformMediaPicture {
        let position = segment.position(at: time)
        if reader?.url != segment.url {
            (reader, current, upcoming) = (nil, nil, nil)
            guard let opened = decoder.openPictures(of: segment.url) else { throw MediaDecodingFailure() }
            reader = (segment.url, opened)
        }
        let isBehind = current.map { MediaTicks($0.time) > position } ?? true
        let isFar = upcoming.map { position - MediaTicks($0.time) > longestSkip } ?? false
        if isBehind || isFar {
            guard let start = position.time, reader?.value.seek(to: start) == true else { throw MediaDecodingFailure() }
            (current, upcoming) = (try read(), nil)
            upcoming = current == nil ? nil : try read()
        }
        while let next = upcoming, MediaTicks(next.time) <= position { (current, upcoming) = (next, try read()) }
        guard let current else { throw MediaDecodingFailure() }
        return current
    }

    private func read() throws -> PlatformMediaPicture? {
        guard !isCancelled() else { throw MediaDecodingFailure() }
        switch reader?.value.read() {
        case let .next(picture)?:
            guard picture.frame.look.turn == .none else { throw MediaDecodingFailure() }
            return picture
        case .ended?: return nil
        case .failed?, nil: throw MediaDecodingFailure()
        }
    }
}

final class MediaPictures {
    static let look = PlatformVideoFrame.Look()
    static let longestSkip = 2.0
    private static let gridScale: Float = 90_000
    private static let gridLengths: ClosedRange<Float> = 1 ... 90_000 * 3600
    private static let black = PlatformColor(space: .sRGB, components: [0, 0, 0, 1])
    let composition: PortableMediaComposition
    let size: (width: Int, height: Int)
    private let pictures: PlatformPictures
    private let cursors: [Int32: MediaPictureCursor]
    var firstCursor: MediaPictureCursor? { composition.pictures.first.flatMap { cursors[$0.id] } }
    private let step: MediaFrameStep
    private var placedLook: PlatformVideoFrame.Look?
    private var isOpaque = true
    private lazy var ownRenderer: PlatformPictureRenderer? = {
        if case let .filter(_, _, renderer, _) = composition.rule { return renderer }
        return nil
    }()
    private lazy var renderer = ownRenderer ?? pictures.renderer(managesColor: true)

    init?(_ composition: PortableMediaComposition, _ decoder: PlatformMediaDecoding, _ output: PlatformPictures, longestSkip: Double = MediaPictures.longestSkip, isCancelled: @escaping () -> Bool = { false }, after earlier: MediaPictures? = nil) {
        let size = composition.renderSize
        guard let width = Int(exactly: size.width.rounded()), let height = Int(exactly: size.height.rounded()),
              PlatformVideoFrame.bytes(width: width, height: height) > 0, let first = composition.pictures.first else { return nil }
        (self.composition, pictures, self.size) = (composition, output, (width, height))
        let skip = MediaTicks(edit: longestSkip)
        cursors = Dictionary(uniqueKeysWithValues: composition.pictures.map { track in
            let open = earlier?.cursors[track.id].flatMap { $0.longestSkip == skip && $0.track.segments.elementsEqual(track.segments) { $0.hasSamePictures(as: $1) } ? $0 : nil }
            open?.isCancelled = isCancelled
            return (track.id, open ?? MediaPictureCursor(track, decoder, longestSkip, isCancelled))
        })
        switch composition.rule {
        case let .filter(_, step?, _, _): self.step = step
        case let .compositor(_, step, _), let .placed(_, step, _): self.step = step
        default:
            let length = Self.gridScale / Float(first.frameRate)
            step = (Self.gridLengths.contains(length) ? Int64(length) : 3000, Int32(Self.gridScale))
        }
        guard step.value > 0, step.timescale > 0 else { return nil }
    }

    func time(after time: MediaTicks?) throws -> MediaTicks? {
        guard let time else { return .zero }
        switch composition.rule {
        case .compositor: return tick(after: time, before: composition.length)
        case .placed: return tick(after: time, before: composition.pictures.first?.end ?? .zero)
        case .plain, .filter: break
        }
        guard let track = composition.pictures.first else { return nil }
        if let next = try cursors[track.id]?.change(after: time) { return next < track.end ? next : nil }
        return tick(after: time, before: track.end)
    }

    func time(near time: MediaTicks) -> MediaTicks? {
        guard let track = composition.pictures.first else { return nil }
        let isTimed: Bool, span: MediaSpan
        switch composition.rule {
        case .compositor: (isTimed, span) = (true, MediaSpan(.zero, composition.length))
        case .placed: (isTimed, span) = (true, track.span)
        case .plain, .filter: (isTimed, span) = (false, track.span)
        }
        guard span.duration > .zero else { return nil }
        let nearest = max(span.start, min(time, span.end - MediaTicks(value: 1))), length = MediaTicks(index: 1, of: step)
        guard isTimed, length > .zero else { return nearest }
        var index = nearest.value / length.value + 1
        while index > 0, MediaTicks(index: index, of: step) > nearest { index -= 1 }
        return max(span.start, MediaTicks(index: index, of: step))
    }

    private func tick(after time: MediaTicks, before end: MediaTicks) -> MediaTicks? {
        let length = MediaTicks(index: 1, of: step)
        guard length > .zero else { return nil }
        var index = time.value / length.value
        while MediaTicks(index: index, of: step) <= time { index += 1 }
        let next = MediaTicks(index: index, of: step)
        return next < end ? next : nil
    }

    func image(at time: MediaTicks) throws -> PlatformImage? {
        let bounds = NSMakeRect(0, 0, CGFloat(size.width), CGFloat(size.height))
        guard let picture = try picture(at: time) else { return nil }
        if isOpaque, NSEqualRects(picture.extent, bounds), let image = ownRenderer?.image(picture, in: bounds) {
            isOpaque = image.pixels?.isOpaque == true
            if isOpaque { return image }
        }
        return renderer.image(picture.composited(over: pictures.color(Self.black)), in: bounds)
    }

    func frame(at time: MediaTicks) throws -> PlatformVideoFrame {
        if case let .placed(_, _, transform) = composition.rule, let track = composition.pictures.first, let frame = try cursors[track.id]?.frame(at: time) {
            let look = placedLook ?? frame.look
            placedLook = look
            if frame.look == look, let placed = frame.placed(by: Self.fitted(frame, track, transform), width: size.width, height: size.height) { return placed }
            guard let image = try image(at: time), let frame = PlatformVideoFrame(image, look: look) else { throw MediaDecodingFailure() }
            return frame
        }
        if case .plain = composition.rule, let track = composition.pictures.first, let frame = try cursors[track.id]?.frame(at: time), frame.look == Self.look,
           let turned = frame.turned(by: track.transform), (turned.width, turned.height) == size { return turned }
        guard let image = try image(at: time), let frame = PlatformVideoFrame(image, look: Self.look) else { throw MediaDecodingFailure() }
        return frame
    }

    func shown(at time: MediaTicks) throws -> PlatformVideoFrame {
        guard case .plain = composition.rule, let track = composition.pictures.first, let index = track.index(at: time), let frame = try cursors[track.id]?.frame(at: time),
              [track.size, track.segments[index].size].allSatisfy({ $0.width == CGFloat(frame.width) && $0.height == CGFloat(frame.height) }),
              let shown = frame.shown(by: track.transform) ?? frame.turned(by: track.transform) else { return try self.frame(at: time) }
        return shown
    }

    private static func fitted(_ frame: PlatformVideoFrame, _ track: MediaTimeline, _ transform: AffineTransform) -> AffineTransform {
        var result = AffineTransform(scaleByX: track.size.width / CGFloat(frame.width), byY: track.size.height / CGFloat(frame.height))
        result.append(transform)
        return result
    }

    private func picture(at time: MediaTicks) throws -> PlatformPicture? {
        switch composition.rule {
        case .plain: return try source(at: time)
        case let .filter(_, _, _, render): return render(try source(at: time), time.seconds)
        case let .placed(size, _, transform):
            guard let track = composition.pictures.first, let frame = try cursors[track.id]?.frame(at: time) else { return nil }
            guard let image = frame.image else { throw MediaDecodingFailure() }
            let edges = CGSize(width: CGFloat(frame.width), height: CGFloat(frame.height))
            return pictures.picture(image).transformed(by: MediaOrientation.upward(Self.fitted(frame, track, transform), edges, in: size))
        case let .compositor(_, _, instructions):
            guard let instruction = instructions.first(where: { $0.span.contains(time) }) else { return nil }
            var sources: [Int32: PlatformPicture] = [:]
            for track in composition.pictures where instruction.trackIDs.contains(track.id) {
                let shown = min(time, track.end - MediaTicks(value: 1))
                sources[track.id] = try cursors[track.id]?.frame(at: shown)?.image.map(pictures.picture)
            }
            return instruction.render(time.seconds) { sources[$0] }
        }
    }

    private func source(at time: MediaTicks) throws -> PlatformPicture {
        guard let track = composition.pictures.first, let index = track.index(at: time), let frame = try cursors[track.id]?.frame(at: time) else { return pictures.color(Self.black) }
        guard let image = frame.image else { throw MediaDecodingFailure() }
        let size = track.transform == AffineTransform() ? track.size : track.segments[index].size
        let orientation = MediaOrientation(track.transform, size), picture = pictures.picture(image)
        let scale = AffineTransform(scaleByX: size.width / CGFloat(frame.width), byY: size.height / CGFloat(frame.height))
        let shown = scale == AffineTransform() ? picture : picture.transformed(by: scale)
        return orientation.isIdentity ? shown : shown.transformed(by: orientation.transform)
    }
}
