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
    private typealias Lookup = (uri: String, name: String, source: FileVersion)

    private enum Job: Hashable {
        case read(uri: String, source: FileVersion, flavor: LinuxThumbnailFlavor, cacheFile: FileVersion)
        case service(LinuxThumbnailRequest, source: FileVersion)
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
            guard let source = Self.fileVersion(path) else { return deliver { completion(nil) } }
            let lookup: Lookup = (uri, LinuxThumbnailName.md5(uri) + ".png", source)
            let fitting = LinuxThumbnailFlavor.allCases.filter { $0.pixels >= pixels }
            let answer = { (image: PlatformImage?) in
                let current = image.flatMap { Self.fileVersion(path) == source ? $0 : nil }
                deliver { completion(current.flatMap { Self.fitted($0, side: side, scale: scale) }) }
            }
            cached(lookup, in: fitting) { [self] image in
                if let image { return answer(image) }
                let smaller = LinuxThumbnailFlavor.allCases.reversed().filter { $0.pixels < pixels }
                guard let flavor = fitting.first, let mimeType = mimeType(path) else {
                    return cached(lookup, in: smaller, completion: answer)
                }

                let request = LinuxThumbnailRequest(uri: uri, mimeType: mimeType, flavor: flavor)
                let job = Job.service(request, source: source)
                guard start(job, answer) else { return }
                let pending = Pending { [self] in
                    let finish = takeAnswers(job)
                    work { [self] in
                        guard Self.fileVersion(path) == source else { return finish(nil) }
                        cached(lookup, in: fitting + smaller, completion: finish)
                    }
                }
                schedule(timeout) { pending.finish() }
                pending.keep(bus.createThumbnail(request) { pending.finish() })
            }
        }
    }

    private func start(_ job: Job, _ answer: @escaping (PlatformImage?) -> Void) -> Bool {
        lock.withLock {
            waiting[job, default: []].append(answer)
            return waiting[job]?.count == 1
        }
    }

    private func takeAnswers(_ job: Job) -> (PlatformImage?) -> Void {
        let answers = lock.withLock { waiting.removeValue(forKey: job) }
        return { image in answers?.forEach { $0(image) } }
    }

    private func cached(_ lookup: Lookup, in flavors: [LinuxThumbnailFlavor], from startIndex: Int = 0,
                        completion: @escaping (PlatformImage?) -> Void) {
        for index in startIndex..<flavors.count {
            let flavor = flavors[index]
            let path = "\(directory)/\(flavor.rawValue)/\(lookup.name)"
            guard let cacheFile = Self.fileVersion(path) else { continue }
            let job = Job.read(uri: lookup.uri, source: lookup.source, flavor: flavor, cacheFile: cacheFile)
            let first = start(job) { [self] image in
                if let image { return completion(image) }
                cached(lookup, in: flavors, from: index + 1, completion: completion)
            }
            guard first else { return }
            let picture = bus.decodeThumbnail(at: path, maximumPixels: flavor.pixels)
            let finish = takeAnswers(job)
            guard let picture, picture.uri == lookup.uri, let seconds = picture.modificationTime.flatMap(Self.seconds),
                  seconds == Int(exactly: lookup.source.modified.timeIntervalSince1970.rounded(.down)),
                  max(picture.image.width, picture.image.height) <= flavor.pixels else { return finish(nil) }
            return finish(picture.image)
        }
        completion(nil)
    }

    private func mimeType(_ path: String) -> String? {
        guard let type = bus.mimeType(forFileName: (path as NSString).lastPathComponent)?.lowercased(), type.utf8.count <= 255,
              type != "application/octet-stream" else { return nil }
        return type
    }

    private static func seconds(_ text: String) -> Int? {
        Int(text.prefix { $0 != "." })
    }

    private struct FileVersion: Hashable {
        let modified: Date
        let device, inode, size: UInt64?
    }

    private static func fileVersion(_ path: String) -> FileVersion? {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: resolved),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let modified = attributes[.modificationDate] as? Date else { return nil }
        func number(_ key: FileAttributeKey) -> UInt64? { (attributes[key] as? NSNumber)?.uint64Value }
        return FileVersion(modified: modified, device: number(.systemNumber), inode: number(.systemFileNumber), size: number(.size))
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
