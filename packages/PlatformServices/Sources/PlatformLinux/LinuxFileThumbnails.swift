import Foundation
import PlatformServices

public enum LinuxThumbnailFlavor: String, CaseIterable {
    case normal
    case large
    case extraLarge = "x-large"
    case doubleExtraLarge = "xx-large"

    public var pixels: Int {
        switch self {
        case .normal: return 128
        case .large: return 256
        case .extraLarge: return 512
        case .doubleExtraLarge: return 1024
        }
    }
}

public struct LinuxThumbnailRequest: Hashable {
    public let uri: String
    public let mimeType: String
    public let flavor: LinuxThumbnailFlavor
}

public struct LinuxThumbnailPicture {
    public let image: PlatformImage
    public let uri: String?
    public let modificationTime: String?

    public init(image: PlatformImage, uri: String?, modificationTime: String?) {
        (self.image, self.uri, self.modificationTime) = (image, uri, modificationTime)
    }
}

public protocol LinuxThumbnailBus: PortalWorkspaceBus {
    func mimeType(forFileName name: String) -> String?
    func decodeThumbnail(at path: String, maximumPixels: Int) -> LinuxThumbnailPicture?
    func createThumbnail(_ request: LinuxThumbnailRequest, finished: @escaping () -> Void) -> PlatformObservation
}

final class LinuxFileThumbnails {
    typealias Schedule = (TimeInterval, @escaping () -> Void) -> Void

    private struct Job: Hashable {
        let request: LinuxThumbnailRequest
        let modified: Int
    }

    private let lock = NSLock()
    private var waiting: [Job: [(PlatformImage?) -> Void]] = [:]
    private let bus: LinuxThumbnailBus
    private let directory: String
    private let timeout: TimeInterval
    private let work: (@escaping () -> Void) -> Void
    private let deliver: (@escaping () -> Void) -> Void
    private let schedule: Schedule

    init(bus: LinuxThumbnailBus,
         directory: String = LinuxFileThumbnails.cacheDirectory(ProcessInfo.processInfo.environment, home: NSHomeDirectory()),
         timeout: TimeInterval = 10,
         work: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.global(qos: .userInitiated).async(execute: $0) },
         deliver: @escaping (@escaping () -> Void) -> Void,
         schedule: @escaping Schedule = { DispatchQueue.global().asyncAfter(deadline: .now() + $0, execute: $1) }) {
        (self.bus, self.directory, self.timeout) = (bus, directory, timeout)
        (self.work, self.deliver, self.schedule) = (work, deliver, schedule)
    }

    static func cacheDirectory(_ environment: [String: String], home: String) -> String {
        let configured = environment["XDG_CACHE_HOME"] ?? ""
        return ((configured.hasPrefix("/") ? configured : home + "/.cache") as NSString).appendingPathComponent("thumbnails")
    }

    static func uri(forPath path: String) -> String? {
        let unescaped = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789!$&'()*+,-./:=@_~")
        return path.addingPercentEncoding(withAllowedCharacters: unescaped).map { "file://" + $0 }
    }

    func thumbnail(forPath path: String?, size: CGSize, scale: CGFloat, completion: @escaping (PlatformImage?) -> Void) {
        let side = max(size.width, size.height)
        guard size.width > 0, size.height > 0, side.isFinite, scale > 0, scale.isFinite, let path, let uri = Self.uri(forPath: path) else {
            return deliver { completion(nil) }
        }
        let pixels = Int(min(side * scale, 1024).rounded(.up))
        let deliver = self.deliver
        work { [self] in
            guard let modified = Self.modificationTime(path) else { return deliver { completion(nil) } }
            let lookup = Lookup(uri: uri, name: LinuxThumbnailName.md5(uri) + ".png", modified: modified)
            let fitting = LinuxThumbnailFlavor.allCases.filter { $0.pixels >= pixels }
            let answer = { (image: PlatformImage?) in
                deliver { completion(image.flatMap { Self.fitted($0, side: side, scale: scale) }) }
            }
            if let image = cached(lookup, in: fitting) { return answer(image) }
            let smaller = { [self] in cached(lookup, in: LinuxThumbnailFlavor.allCases.reversed().filter { $0.pixels < pixels }) }
            guard let flavor = fitting.first, let mimeType = mimeType(path) else { return answer(smaller()) }

            let request = LinuxThumbnailRequest(uri: uri, mimeType: mimeType, flavor: flavor)
            let job = Job(request: request, modified: modified)
            let first = lock.withLock {
                waiting[job, default: []].append(answer)
                return waiting[job]?.count == 1
            }
            guard first else { return }
            let pending = Pending { [self] in
                let answers = lock.withLock { waiting.removeValue(forKey: job) }
                work { [self] in
                    let isUnchanged = Self.modificationTime(path) == modified
                    let image = isUnchanged ? cached(lookup, in: fitting) ?? smaller() : nil
                    answers?.forEach { $0(image) }
                }
            }
            pending.keep(bus.createThumbnail(request) { pending.finish() })
            schedule(timeout) { pending.finish() }
        }
    }

    private struct Lookup {
        let uri: String
        let name: String
        let modified: Int
    }

    private func cached(_ lookup: Lookup, in flavors: [LinuxThumbnailFlavor]) -> PlatformImage? {
        for flavor in flavors {
            let path = "\(directory)/\(flavor.rawValue)/\(lookup.name)"
            guard Self.modificationTime(path) != nil, let picture = bus.decodeThumbnail(at: path, maximumPixels: flavor.pixels),
                  picture.uri == lookup.uri, picture.modificationTime.flatMap(Self.seconds) == lookup.modified,
                  max(picture.image.width, picture.image.height) <= flavor.pixels else { continue }
            return picture.image
        }
        return nil
    }

    private func mimeType(_ path: String) -> String? {
        guard let type = bus.mimeType(forFileName: (path as NSString).lastPathComponent)?.lowercased(), type.utf8.count <= 255,
              type != "application/octet-stream" else { return nil }
        return type
    }

    private static func seconds(_ text: String) -> Int? {
        Int(text.prefix { $0 != "." })
    }

    private static func modificationTime(_ path: String) -> Int? {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: resolved), attributes[.type] as? FileAttributeType == .typeRegular,
              let date = attributes[.modificationDate] as? Date else { return nil }
        return Int(exactly: date.timeIntervalSince1970.rounded(.down))
    }

    private static func fitted(_ image: PlatformImage, side: CGFloat, scale: CGFloat) -> PlatformImage? {
        let longest = CGFloat(max(image.width, image.height))
        guard longest > 0 else { return nil }
        let isReduced = LinuxThumbnailFlavor.allCases.contains { CGFloat($0.pixels) == longest }
        return PlatformImage(width: image.width, height: image.height, scale: isReduced ? longest / side : max(scale, longest / side), storage: image.storage)
    }
}

private final class Pending {
    private let lock = NSLock()
    private var completion: (() -> Void)?
    private var observation: PlatformObservation?

    init(_ completion: @escaping () -> Void) { self.completion = completion }

    func keep(_ observation: PlatformObservation) {
        let isFinished = lock.withLock { () -> Bool in
            if completion != nil { self.observation = observation }
            return completion == nil
        }
        if isFinished { observation.cancel() }
    }

    func finish() {
        let (completion, observation) = lock.withLock { () -> ((() -> Void)?, PlatformObservation?) in
            defer { (self.completion, self.observation) = (nil, nil) }
            return (self.completion, self.observation)
        }
        observation?.cancel()
        completion?()
    }
}
