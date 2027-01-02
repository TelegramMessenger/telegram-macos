import Foundation

final class MediaPictureCursor {
    let longestSkip: MediaTicks
    let segments: [MediaSegment]
    private let decoder: PlatformMediaDecoding
    private var reader: (url: URL, value: PlatformMediaPictureReader)?
    private var place = 0
    private var current: PlatformMediaPicture?
    private var upcoming: PlatformMediaPicture?
    var isCancelled: () -> Bool

    init(_ segments: [MediaSegment], _ decoder: PlatformMediaDecoding, _ longestSkip: MediaTicks, _ isCancelled: @escaping () -> Bool) {
        (self.segments, self.decoder, self.longestSkip, self.isCancelled) = (segments, decoder, longestSkip, isCancelled)
    }

    func shot(at time: MediaTicks) throws -> (frame: PlatformVideoFrame, segment: MediaSegment)? {
        if !segments.indices.contains(place) || !segments[place].span.contains(time) {
            guard let found = segments.firstIndex(where: { $0.span.contains(time) }) else { return nil }
            place = found
        }
        let segment = segments[place]
        let position = segment.source + (time - segment.span.lowerBound)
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
        return (current.frame, segment)
    }

    func change(after time: MediaTicks) throws -> MediaTicks? {
        guard let segment = try shot(at: time)?.segment else { return nil }
        let end = segment.span.upperBound
        return min(upcoming.map { segment.span.lowerBound + (MediaTicks($0.time) - segment.source) } ?? end, end)
    }

    private func read() throws -> PlatformMediaPicture? {
        guard !isCancelled() else { throw MediaDecodingFailure() }
        switch reader?.value.read() {
        case let .next(picture)? where picture.frame.look.turn == .none: return picture
        case .ended?: return nil
        default: throw MediaDecodingFailure()
        }
    }
}

final class MediaPictures {
    static let look = PlatformVideoFrame.Look()
    static let longestSkip = 2.0
    private static let black = PlatformColor(space: .sRGB, components: [0, 0, 0, 1])
    let composition: PortableMediaComposition
    let size: (width: Int, height: Int)
    private let pictures: PlatformPictures
    private let cursors: [Int32: MediaPictureCursor]
    private let track: MediaTrack
    var firstCursor: MediaPictureCursor? { cursors[track.id] }
    private let step: MediaFrameStep
    private let isTimed: Bool
    private let span: Range<MediaTicks>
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
              PlatformVideoFrame.bytes(width: width, height: height) > 0, let track = composition.plan.pictures.first else { return nil }
        (self.composition, pictures, self.size, self.track) = (composition, output, (width, height), track)
        let skip = MediaTicks(edit: longestSkip)
        cursors = Dictionary(uniqueKeysWithValues: composition.plan.pictures.map { track in
            let open = earlier?.cursors[track.id].flatMap { cursor in
                cursor.longestSkip == skip && cursor.segments.elementsEqual(track.segments) { ($0.url, $0.source, $0.span) == ($1.url, $1.source, $1.span) } ? cursor : nil
            }
            open?.isCancelled = isCancelled
            return (track.id, open ?? MediaPictureCursor(track.segments, decoder, skip, isCancelled))
        })
        switch composition.rule {
        case .plain, .filter(_, nil, _, _): (step, isTimed, span) = ((track.step, 90_000), false, track.span)
        case let .filter(_, step?, _, _): (self.step, isTimed, span) = (step, false, track.span)
        case let .compositor(_, step, _): (self.step, isTimed, span) = (step, true, .zero ..< composition.length)
        case let .placed(_, step, _): (self.step, isTimed, span) = (step, true, track.span)
        }
        guard step.value > 0, step.timescale > 0 else { return nil }
    }

    func time(after time: MediaTicks?) throws -> MediaTicks? {
        guard let time else { return .zero }
        let next = isTimed ? nil : try firstCursor?.change(after: time)
        return (next ?? tick(after: time)).flatMap { $0 < span.upperBound ? $0 : nil }
    }

    func time(near time: MediaTicks) -> MediaTicks? {
        guard !span.isEmpty else { return nil }
        let nearest = max(span.lowerBound, min(time, span.upperBound - MediaTicks(value: 1)))
        return isTimed ? max(span.lowerBound, tick(after: nearest, offset: -1) ?? nearest) : nearest
    }

    private func tick(after time: MediaTicks, offset: Int64 = 0) -> MediaTicks? {
        guard MediaTicks(index: 1, of: step) > .zero else { return nil }
        let scale = Int64(MediaTicks.scale), steps = Int64(step.timescale), (seconds, rest) = time.value.quotientAndRemainder(dividingBy: scale)
        var index = (seconds * steps + rest * steps / scale) / step.value
        while MediaTicks(index: index, of: step) <= time { index += 1 }
        return MediaTicks(index: index + offset, of: step)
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
        var look = Self.look
        if case let .placed(_, _, transform) = composition.rule, let frame = try firstCursor?.shot(at: time)?.frame {
            look = placedLook ?? frame.look
            placedLook = look
            if frame.look == look, let placed = frame.placed(by: fitted(frame, transform), width: size.width, height: size.height) { return placed }
        }
        if case .plain = composition.rule, let frame = try firstCursor?.shot(at: time)?.frame, frame.look == look,
           let turned = frame.turned(by: track.transform), (turned.width, turned.height) == size { return turned }
        guard let image = try image(at: time), let frame = PlatformVideoFrame(image, look: look) else { throw MediaDecodingFailure() }
        return frame
    }

    func shown(at time: MediaTicks) throws -> PlatformVideoFrame {
        guard case .plain = composition.rule, let (frame, segment) = try firstCursor?.shot(at: time),
              [track.size, segment.size].allSatisfy({ $0.width == CGFloat(frame.width) && $0.height == CGFloat(frame.height) }),
              let shown = frame.shown(by: track.transform) ?? frame.turned(by: track.transform) else { return try self.frame(at: time) }
        return shown
    }

    private func fitted(_ frame: PlatformVideoFrame, _ transform: AffineTransform) -> AffineTransform {
        var result = AffineTransform(scaleByX: track.size.width / CGFloat(frame.width), byY: track.size.height / CGFloat(frame.height))
        result.append(transform)
        return result
    }

    private func picture(at time: MediaTicks) throws -> PlatformPicture? {
        switch composition.rule {
        case .plain: return try source(at: time)
        case let .filter(_, _, _, render): return render(try source(at: time), time.seconds)
        case let .placed(size, _, transform):
            guard let frame = try firstCursor?.shot(at: time)?.frame else { return nil }
            guard let image = frame.image else { throw MediaDecodingFailure() }
            let t = fitted(frame, transform), height = CGFloat(frame.height)
            return pictures.picture(image).transformed(by: AffineTransform(m11: t.m11, m12: -t.m12, m21: -t.m21, m22: t.m22, tX: t.tX + t.m21 * height, tY: size.height - t.tY - t.m22 * height))
        case let .compositor(_, _, instructions):
            guard let instruction = instructions.first(where: { $0.span.contains(time) }) else { return nil }
            var sources: [Int32: PlatformPicture] = [:]
            for track in composition.plan.pictures where instruction.trackIDs.contains(track.id) {
                let shown = min(time, track.span.upperBound - MediaTicks(value: 1))
                sources[track.id] = try cursors[track.id]?.shot(at: shown)?.frame.image.map(pictures.picture)
            }
            return instruction.render(time.seconds) { sources[$0] }
        }
    }

    private func source(at time: MediaTicks) throws -> PlatformPicture {
        guard let (frame, segment) = try firstCursor?.shot(at: time) else { return pictures.color(Self.black) }
        guard let image = frame.image else { throw MediaDecodingFailure() }
        let size = track.transform == AffineTransform() ? track.size : segment.size, picture = pictures.picture(image)
        let scale = AffineTransform(scaleByX: size.width / CGFloat(frame.width), byY: size.height / CGFloat(frame.height))
        let shown = scale == AffineTransform() ? picture : picture.transformed(by: scale)
        return segment.upright == AffineTransform() ? shown : shown.transformed(by: segment.upright)
    }
}
