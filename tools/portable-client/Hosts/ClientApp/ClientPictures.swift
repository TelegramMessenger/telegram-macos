import CLoomHost
import Foundation
import ImageDecodeIsolated
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientImage {
    private let id = loom_image_create()
    private(set) var bytes = 0
    private(set) var size = CGSize.zero

    deinit { loom_image_close(id) }

    func show(_ width: Int, _ height: Int, _ pixels: [UInt8]) {
        if loom_image_show(id, UInt32(width), UInt32(height), pixels, pixels.count) { (bytes, size) = (pixels.count, CGSize(width: width, height: height)) }
    }

    func show(_ frame: PlatformVideoFrame) {
        let look = frame.look, shape = LoomVideoFrame(width: UInt32(frame.width), height: UInt32(frame.height), turn: look.turn.rawValue, hd: look.matrix == .bt709, full: look.isFullRange)
        if loom_image_show_video(id, shape, frame.planes, frame.planes.count) { (bytes, size) = (frame.width * frame.height * 4, frame.displaySize) }
    }

    func draw(_ canvas: Canvas, _ rect: CGRect, _ radii: Radii = Radii(), picture: CGRect? = nil, tint: Ink? = nil) {
        _ = canvas.image(id, rect, picture: picture ?? rect, radii, time: 0, tint: tint)
    }

    func fill(_ canvas: Canvas, _ rect: CGRect, _ radii: Radii = Radii()) {
        if let whole = ClientShared.cover(rect, size) { draw(canvas, rect, radii, picture: whole) }
    }
}

struct ClientResource {
    let resource: TelegramMediaResource
    let reference: MediaResourceReference
    let type: MediaResourceUserContentType
    let peerId: PeerId?

    var key: String { resource.id.stringRepresentation }

    func fetch(_ box: MediaBox, range: (Range<Int64>, MediaBoxFetchPriority)? = nil) -> Signal<FetchResourceSourceType, FetchResourceError> {
        fetchedMediaResource(mediaBox: box, userLocation: peerId.map { .peer($0) } ?? .other, userContentType: type, reference: reference, range: range)
    }
}

final class ClientPictures {
    private enum State {
        case loading
        case ready(ClientImage)
        case failed
    }

    static let limit = 96 << 20

    let account: Account
    private let decoder: ImageDecodeIsolatedClient
    private let redraw: () -> Void
    private let disposables = DisposableSet()
    private var states: [String: State] = [:]
    private var used: [String: Double] = [:]
    private var files: [String: String] = [:]
    private var fetching = Set<String>()
    private var tries: [String: Int] = [:]
    private var shortages: PlatformObservation?

    init(_ account: Account, decoder: ImageDecodeIsolatedClient = ImageDecodeIsolatedClient(), memory: PlatformMemoryPressure = Platform.current.memoryPressure, redraw: @escaping () -> Void = loom_host_redraw) {
        (self.account, self.decoder, self.redraw) = (account, decoder, redraw)
        shortages = memory.observe(on: .main) { [weak self] _ in self?.release() }
    }

    deinit {
        shortages?.cancel()
        disposables.dispose()
    }

    static var now: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }

    func file(_ source: ClientResource) -> String? {
        let key = source.key
        if let path = files[key] ?? account.postbox.mediaBox.completedResourcePath(source.resource) {
            files[key] = path
            return path
        }
        guard fetching.insert(key).inserted else { return nil }
        disposables.add(source.fetch(account.postbox.mediaBox).start())
        disposables.add((account.postbox.mediaBox.resourceData(source.resource) |> filter { $0.complete } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] data in
            self?.files[key] = data.path
            self?.redraw()
        }))
        return nil
    }

    static func copy(_ path: String, _ done: @escaping (Bool) -> Void) {
        let change = Platform.current.pasteboard.changeCount
        DispatchQueue.global(qos: .userInitiated).async {
            let file = MediaBoxContent.temporaryCopy(path: path, fileName: "photo.jpg").map { URL(fileURLWithPath: $0) }
            guard let file, let data = try? Data(contentsOf: file) else { return DispatchQueue.main.async { done(false) } }
            ImageDecodeIsolatedClient().decode(data, maximumEdge: ImageDecodeRequest.maximumEdge) { result in
                let image = (try? result.get()).flatMap { PlatformImage(width: $0.width, height: $0.height, pixels: PlatformPixels(premultipliedRGBA: Data($0.pixels))) }
                DispatchQueue.main.async {
                    let pasteboard = Platform.current.pasteboard
                    done(pasteboard.changeCount != change || pasteboard.write(fileURLs: [file], images: image.map { [$0] } ?? []) || pasteboard.writeFileURLs([file]))
                }
            }
        }
    }

    func image(_ source: ClientResource, edge: Double) -> ClientImage? { image(source.key, edge) { file(source).map { URL(fileURLWithPath: $0) } } }

    func image(_ file: URL, edge: Double) -> ClientImage? { image(file.path, edge) { file } }

    private func image(_ key: String, _ edge: Double, _ file: () -> URL?) -> ClientImage? {
        let edge = min(ImageDecodeRequest.maximumEdge, max(1, Int(edge.rounded(.up))))
        return image("\(key) \(edge)", edge: edge) { file().flatMap { try? Data(contentsOf: $0) } }
    }

    func tiny(_ data: Data) -> ClientImage? {
        image("tiny \(data.hashValue)", edge: 40, soft: true) { Self.jpeg(data) }
    }

    private func image(_ key: String, edge: Int, soft: Bool = false, _ bytes: () -> Data?) -> ClientImage? {
        switch states[key] {
        case let .ready(image)?:
            used[key] = Self.now
            return image
        case .loading?, .failed?: return nil
        case nil: break
        }
        guard let data = bytes() else { return nil }
        states[key] = .loading
        decoder.decode(data, maximumEdge: edge) { result in
            let result = result.map { soft ? $0.softened() : $0 }
            DispatchQueue.main.async { [weak self] in self?.finish(key, result) }
        }
        return nil
    }

    private func finish(_ key: String, _ result: Result<DecodedImage, IsolatedServiceError>) {
        switch result {
        case let .success(picture):
            let image = ClientImage()
            image.show(picture.width, picture.height, picture.pixels)
            states[key] = .ready(image)
            (used[key], tries[key]) = (Self.now, nil)
            trim(to: Self.limit, before: Self.now - 1)
        case let .failure(error):
            Log.warn("picture \(key): \(error)")
            let count = tries[key, default: 0] + 1
            tries[key] = count
            guard error.mayPass, count < 4 else {
                states[key] = .failed
                break
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(count)) { [weak self] in
                self?.states[key] = nil
                self?.redraw()
            }
        }
        redraw()
    }

    private func release() {
        let start = Self.now
        redraw()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.trim(to: 0, before: start) }
    }

    private func trim(to limit: Int, before start: Double) {
        var kept = states.values.reduce(0) { total, state in
            if case let .ready(image) = state { return total + image.bytes }
            return total
        }
        for (key, time) in used.sorted(by: { $0.value < $1.value }) where kept > limit && time < start {
            if case let .ready(image)? = states[key] { kept -= image.bytes }
            states[key] = nil
            used[key] = nil
        }
    }

    private static let head = Data(base64Encoded: "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDACgcHiMeGSgjISMtKygwPGRBPDc3PHtYXUlkkYCZlo+AjIqgtObDoKrarYqMyP/L2u71////m8H////6/+b9//j/2wBDASstLTw1PHZBQXb4pYyl+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj/wAARCAAAAAADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwA=") ?? Data()

    private static func jpeg(_ tiny: Data) -> Data? {
        let bytes = [UInt8](tiny)
        guard bytes.count > 3, bytes[0] == 1 else { return nil }
        var result = [UInt8](head)
        (result[164], result[166]) = (bytes[1], bytes[2])
        return Data(result + bytes[3...] + [0xff, 0xd9])
    }
}

extension IsolatedServiceError {
    var mayPass: Bool {
        switch self {
        case .overloaded, .cancelled, .deadlineExceeded, .timeLimitExceeded, .connectionLost: return true
        default: return false
        }
    }
}

private extension DecodedImage {
    func softened() -> DecodedImage {
        var pixels = pixels
        for step in [(4, width, height, width * 4), (width * 4, height, width, 4), (4, width, height, width * 4), (width * 4, height, width, 4)] { Self.blur(&pixels, stride: step.0, count: step.1, lines: step.2, next: step.3) }
        return DecodedImage(width: width, height: height, pixels: pixels) ?? self
    }

    private static func blur(_ pixels: inout [UInt8], stride: Int, count: Int, lines: Int, next: Int) {
        let source = pixels
        for line in 0 ..< lines {
            for index in 0 ..< count {
                let places = (-2 ... 2).map { line * next + min(max(0, index + $0), count - 1) * stride }
                for channel in 0 ..< 4 { pixels[line * next + index * stride + channel] = UInt8(places.reduce(0) { $0 + Int(source[$1 + channel]) } / 5) }
            }
        }
    }
}
