import Foundation
import CoreGraphics
import Accelerate
import ImageIO
import IOSurface
import ImageDecodeCore
import ImageDecodeNative
import Svg
import ImageDecodeTransport
import BoundedInflateNative
import BoundedMemory
import ImageDecodeTransportNative
import ServiceSandbox

public final class ImageDecodeService: NSObject, NSXPCListenerDelegate {
    public static let decodeWorkerCount = min(8, max(2, ProcessInfo.processInfo.activeProcessorCount / 2))
    public var requiresSandbox = true
    private let lock = NSLock()
    private var connections: [ObjectIdentifier: NSXPCConnection] = [:]
    private let idle: ImageDecodeIdleExit?

    public static func loadedFrameworks() -> (paths: [String], appKitLoadBacktrace: [String]) {
        return (ImageDecodeLoadedFrameworks(), ImageDecodeAppKitLoadBacktrace())
    }

    public static func run() -> Never {
        ImageDecodeCrashMarker.install()
        ImageDecodeWatchdog.shared.start()
        let service = ImageDecodeService(idleTimeout: 30)
        let listener = NSXPCListener.service()
        listener.delegate = service
        withExtendedLifetime(service) { listener.resume() }
        _exit(EXIT_FAILURE)
    }

    public override init() {
        idle = nil
        super.init()
    }

    public init(idleTimeout: TimeInterval, terminate: @escaping () -> Void = { _exit(EXIT_SUCCESS) }) {
        idle = ImageDecodeIdleExit(timeout: idleTimeout, terminate: terminate)
        super.init()
        idle?.start()
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let key = ObjectIdentifier(connection)
        let session = ImageDecodeSession(sandboxed: !requiresSandbox || ServiceSandbox.isActive, idle: idle)
        connection.exportedInterface = ImageDecodeLimits.interface()
        connection.exportedObject = ImageDecodeServiceTransport(session)
        lock.lock()
        connections[key] = connection
        lock.unlock()
        connection.invalidationHandler = { [weak self, weak session] in
            session?.close()
            guard let self = self else { return }
            self.lock.lock()
            self.connections.removeValue(forKey: key)
            self.lock.unlock()
        }
        connection.interruptionHandler = { [weak session] in session?.close() }
        connection.resume()
        return true
    }

    public func invalidateAll() {
        lock.lock()
        let connections = Array(self.connections.values)
        lock.unlock()
        connections.forEach { $0.invalidate() }
    }
}

final class ImageDecodeSession: NSObject, ImageDecodeServiceXPC, ImageDecodeMessageHandler {
    private static let workers: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "org.telegram.ImageDecode.work"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = ImageDecodeService.decodeWorkerCount
        return queue
    }()
    private static let admission = ImageDecodeServiceAdmission()
    private let sandboxed: Bool
    private let idle: ImageDecodeIdleExit?
    private let lock = NSLock()
    private var closed = false
    private var board: IOSurface?
    private let admissionID = UUID()
    private var sources: ImageDecodeEngine.SourceSession? = ImageDecodeEngine.SourceSession()

    init(sandboxed: Bool, idle: ImageDecodeIdleExit? = nil) {
        self.sandboxed = sandboxed
        self.idle = idle
        idle?.activity()
    }

    func setVisibleConsumer(_ visible: Bool) {
        lock.lock()
        if !closed { idle?.setVisible(visible, owner: admissionID) }
        lock.unlock()
    }

    func close() {
        lock.lock()
        closed = true
        idle?.setVisible(false, owner: admissionID)
        board = nil
        sources = nil
        lock.unlock()
        Self.admission.removeWaiter(admissionID)
    }
    func ping(reply: @escaping (Bool) -> Void) { reply(sandboxed) }
    func memory(reply: @escaping (UInt64) -> Void) {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        reply(UInt64(max(0, usage.ru_maxrss)))
    }

    func loadedFrameworks(reply: @escaping ([String], [String]) -> Void) {
        let info = ImageDecodeService.loadedFrameworks()
        reply(info.paths, info.appKitLoadBacktrace)
    }

    func attachBoard(_ board: IOSurface) {
        guard ImageDecodeLimits.marker(board, slot: 0) != nil else { return }
        lock.lock()
        self.board = board
        lock.unlock()
    }

    func decodeMessage(_ header: Data, imageData: Data, slot: Int32, reply: @escaping (IOSurface?, Data?, Data?) -> Void) {
        let activity = idle?.beginRequest()
        guard sandboxed, let (requestId, wireOptions) = ImageDecodeWire.decodeRequestHeader(header, inputLength: imageData.count) else {
            reply(nil, nil, nil)
            return
        }
        guard wireOptions.isValid(forInputData: imageData),
              let options = DecodeOptions(wireOptions),
              let inputBytes = wireOptions.requestCost(inputBytes: imageData.count) else {
            reply(nil, nil, ImageDecodeWire.encodeRejected(operation: wireOptions.operation, id: requestId))
            return
        }
        lock.lock()
        let closed = self.closed
        let board = self.board
        let sources = self.sources
        lock.unlock()
        guard !closed else {
            reply(nil, nil, ImageDecodeWire.encodeRejected(operation: wireOptions.operation, id: requestId))
            return
        }
        guard let ticket = Self.admission.reserve(owner: admissionID, bytes: inputBytes) else {
            reply(nil, nil, ImageDecodeWire.encodeReplyHeader(.busy, operation: wireOptions.operation, id: requestId)?.header)
            return
        }
        Self.workers.addOperation { [weak self, activity] in
            autoreleasepool {
                defer { ticket.release(); activity?.finish() }
                guard let self = self else {
                    reply(nil, nil, ImageDecodeWire.encodeRejected(operation: wireOptions.operation, id: requestId))
                    return
                }
                self.lock.lock()
                let closed = self.closed
                self.lock.unlock()
                guard !closed else {
                    reply(nil, nil, ImageDecodeWire.encodeRejected(operation: wireOptions.operation, id: requestId))
                    return
                }
                let marker = board.flatMap { ImageDecodeLimits.marker($0, slot: slot) }
                var outputTicket: ImageDecodeServiceAdmission.Ticket?
                let result = ImageDecodeWatchdog.shared.guarded(marker: marker) {
                    ImageDecodeEngine.decode(imageData, options: options, session: sources, retainOutput: { outputTicket = $0 })
                }
                ticket.release()
                withExtendedLifetime((board, outputTicket)) {
                    guard let result,
                          let wireReply = ImageDecodeReply(surface: result.0, pixels: result.1, metadata: result.2, expectsPixels: wireOptions.operation == .decode, maximumPixelSize: wireOptions.maxPixelSize),
                          let encoded = ImageDecodeWire.encodeReplyHeader(wireReply, operation: wireOptions.operation, id: requestId) else {
                        reply(nil, nil, ImageDecodeWire.encodeRejected(operation: wireOptions.operation, id: requestId))
                        return
                    }
                    reply(result.0, encoded.pixels, encoded.header)
                }
            }
        }
    }

    func decode(_ data: Data, options: NSDictionary, slot: Int32, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void) {
        let activity = idle?.beginRequest()
        guard sandboxed, !data.isEmpty, data.count <= ImageDecodeLimits.maximumInputBytes, let options = DecodeOptions(options) else { reply(nil, nil, nil); return }
        lock.lock()
        let closed = self.closed
        let board = self.board
        let sources = self.sources
        lock.unlock()
        guard !closed else { reply(nil, nil, nil); return }
        let inputBytes = data.count + options.slotBytes + (options.displayColorSpace?.profile.count ?? 0)
        guard let ticket = Self.admission.reserve(owner: admissionID, bytes: inputBytes) else {
            reply(nil, nil, ["status": "busy"])
            return
        }
        Self.workers.addOperation { [weak self, activity] in
            autoreleasepool {
                defer { ticket.release(); activity?.finish() }
                guard let self = self else { reply(nil, nil, nil); return }
                self.lock.lock()
                let closed = self.closed
                self.lock.unlock()
                guard !closed else { reply(nil, nil, nil); return }
                let marker = board.flatMap { ImageDecodeLimits.marker($0, slot: slot) }
                var outputTicket: ImageDecodeServiceAdmission.Ticket?
                let result = ImageDecodeWatchdog.shared.guarded(marker: marker) { ImageDecodeEngine.decode(data, options: options, session: sources, retainOutput: { outputTicket = $0 }) }
                ticket.release()
                withExtendedLifetime((board, outputTicket)) { reply(result?.0, result?.1, result?.2) }
            }
        }
    }

}

struct DecodeOptions {
    private static let colorSpaces = ImageDecodeCache<NSData, ImageDecodeColorSpace>(maximumCost: 4 * 1024 * 1024, maximumCount: 8, maximumAge: 120)
    let maximum: Int
    let index: Int
    let thumbnail: Bool
    let transform: Bool
    let incremental: Bool
    let probe: Bool
    let format: ImageDecodeFormat
    let size: CGSize
    let stickerSide: Double
    let scale: Double
    let opaque: Bool
    let background: CGColor?
    let foreground: CGColor?
    let slots: [NSDictionary]
    let slotBytes: Int
    let gifSession: Bool
    let webPSession: Bool
    let displayColorSpace: ImageDecodeColorSpace?
    let preserveSourceColorSpace: Bool
    let preserveSourceBitDepth: Bool
    let restrictImageFormats: Bool

    init?(_ wire: ImageDecodeRequestOptions) {
        guard wire.isValid else { return nil }
        self.maximum = wire.maxPixelSize
        self.index = wire.frameIndex
        self.thumbnail = wire.thumbnail
        self.transform = wire.transform
        self.incremental = wire.incremental
        self.probe = wire.probeOnly
        self.format = wire.format
        self.size = CGSize(width: wire.resolvedWidth, height: wire.resolvedHeight)
        self.stickerSide = wire.stickerSide
        self.scale = wire.scale
        self.opaque = wire.opaque
        self.background = wire.backgroundRGBA.flatMap(Self.colorComponents)
        self.foreground = wire.foregroundRGBA.flatMap(Self.colorComponents)
        self.slots = wire.svgSlots.map { ["pixels": $0.pixels, "width": $0.width, "height": $0.height, "pattern": $0.pattern] as NSDictionary }
        self.slotBytes = wire.slotBytes
        self.gifSession = wire.gifSession
        self.webPSession = wire.webPSession
        self.preserveSourceColorSpace = wire.preserveSourceColorSpace
        self.preserveSourceBitDepth = wire.preserveSourceBitDepth
        self.restrictImageFormats = wire.restrictImageFormats
        if let profile = wire.displayColorSpaceProfile {
            guard let cached = Self.resolvedColorSpace(profile) else { return nil }
            self.displayColorSpace = cached
        } else {
            self.displayColorSpace = nil
        }
    }

    init?(_ values: NSDictionary) {
        guard values.count <= 20, let maximum = values["maximum"] as? Int, maximum > 0, maximum <= ImageDecodeLimits.maximumSide,
              let index = values["index"] as? Int, (0 ..< ImageDecodeLimits.maximumFrames).contains(index),
              let rawFormat = values["format"] as? Int, let format = ImageDecodeFormat(rawValue: rawFormat) else { return nil }
        let width = (values["width"] as? Double) ?? Double(maximum)
        let height = (values["height"] as? Double) ?? Double(maximum)
        let scale = (values["scale"] as? Double) ?? 1
        guard width.isFinite, height.isFinite, scale.isFinite, width > 0, height > 0, scale > 0, scale <= 4,
              width * scale <= Double(ImageDecodeLimits.maximumSide), height * scale <= Double(ImageDecodeLimits.maximumSide) else { return nil }
        if format != .automatic && format != .webP && format.pluginImageType == nil && !ImageDecodeLimits.validOutput(width: Int(ceil(width * scale)), height: Int(ceil(height * scale))) { return nil }
        let slotArray = values["slots"] as? NSArray ?? []
        guard slotArray.count <= 16, let slots = slotArray as? [NSDictionary] else { return nil }
        var slotBytes = 0
        for slot in slots {
            guard let pixels = slot["pixels"] as? Data, let w = slot["width"] as? Int, let h = slot["height"] as? Int,
                  ImageDecodeLimits.validOutput(width: w, height: h), pixels.count == w * h * 4, pixels.count <= 4 * 1024 * 1024 else { return nil }
            slotBytes += pixels.count
        }
        guard slotBytes <= 16 * 1024 * 1024 else { return nil }
        self.maximum = maximum
        self.index = index
        self.thumbnail = values["thumbnail"] as? Bool ?? true
        self.transform = values["transform"] as? Bool ?? true
        self.incremental = values["incremental"] as? Bool ?? false
        self.probe = values["probe"] as? Bool ?? false
        self.format = format
        self.size = CGSize(width: width, height: height)
        self.scale = scale
        stickerSide = values["stickerSide"] as? Double ?? 512
        guard (1...65536).contains(stickerSide) else { return nil }
        self.opaque = values["opaque"] as? Bool ?? false
        self.background = Self.color(values["background"])
        self.foreground = Self.color(values["foreground"])
        self.slots = slots
        self.slotBytes = slotBytes
        self.gifSession = values["gifSession"] as? Bool ?? false
        self.webPSession = values["webPSession"] as? Bool ?? false
        self.preserveSourceColorSpace = values["preserveSourceColorSpace"] as? Bool ?? false
        self.preserveSourceBitDepth = values["preserveSourceBitDepth"] as? Bool ?? false
        self.restrictImageFormats = values["restrictImageFormats"] as? Bool ?? false
        guard !preserveSourceColorSpace || values["colorSpace"] == nil else { return nil }
        if format.pluginImageType != nil {
            guard maximum <= ImageDecodeLimits.maximumPluginImageSide, index == 0, !incremental,
                  !gifSession, !webPSession, !preserveSourceColorSpace, !preserveSourceBitDepth,
                  values["colorSpace"] == nil, slots.isEmpty else { return nil }
        }
        if gifSession && (format != .automatic || self.incremental) { return nil }
        if webPSession && ((format != .automatic && format != .webP) || self.incremental || gifSession) { return nil }
        if let value = values["colorSpace"] {
            guard let profile = value as? Data, !profile.isEmpty, profile.count <= ImageDecodeLimits.maximumColorSpaceBytes,
                  let colorSpace = Self.resolvedColorSpace(profile) else { return nil }
            self.displayColorSpace = colorSpace
        } else {
            self.displayColorSpace = nil
        }
    }

    private static func resolvedColorSpace(_ profile: Data) -> ImageDecodeColorSpace? {
        let key = profile as NSData
        if let cached = colorSpaces.value(forKey: key) { return cached }
        guard let colorSpace = ImageDecodeColorSpace(iccData: profile) else { return nil }
        colorSpaces.insert(colorSpace, forKey: key, cost: profile.count)
        return colorSpace
    }

    private static func color(_ value: Any?) -> CGColor? {
        guard let array = value as? NSArray, array.count == 4, let values = array as? [Double] else { return nil }
        return colorComponents(values)
    }

    private static func colorComponents(_ values: [Double]) -> CGColor? {
        guard values.count == 4, values.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) else { return nil }
        return CGColor(colorSpace: ImageDecodeLimits.colorSpace, components: values.map { CGFloat($0) })
    }
}

public enum ImageDecodeEngine {
    private static let outputBudget = ImageDecodeOutputBudget()
    private static let surfacesAvailable = ImageDecodeLimits.makeBoard() != nil
    final class Source {
        let lock = NSLock()
        let imageIO: CGImageSource?
        let webP: ImageDecodeWebP?
        var retainsGIFCompositor = false
        var previousGIFFrame: Int?
        var retention: [ImageDecodeServiceAdmission.Ticket] = []

        init?(data: Data, options: DecodeOptions) {
            let isWebP = options.format == .webP || (data.count >= 12 && data.prefix(4) == Data("RIFF".utf8) && data.dropFirst(8).prefix(4) == Data("WEBP".utf8))
            if isWebP {
                self.webP = ImageDecodeWebP(data: data)
                self.imageIO = nil
                guard webP != nil else { return nil }
            } else {
                self.webP = nil
                guard ImageDecodeImageIORestriction.apply(options.restrictImageFormats) else { return nil }
                let properties = [kCGImageSourceShouldCache: false] as CFDictionary
                if options.incremental {
                    let source = CGImageSourceCreateIncremental(properties)
                    CGImageSourceUpdateData(source, data as CFData, false)
                    self.imageIO = source
                } else {
                    self.imageIO = CGImageSourceCreateWithData(data as CFData, properties)
                }
                guard imageIO != nil else { return nil }
            }
        }
    }

    final class SourceSession {
        fileprivate enum Lookup {
            case ready(Source)
            case busy
            case invalid
        }

        private static let gifAdmission = ImageDecodeServiceAdmission(maximumCount: 4, maximumBytes: 4)
        private static let webPAdmission = ImageDecodeServiceAdmission(maximumCount: 16, maximumBytes: 16)
        private static let memory = ImageDecodeOutputBudget(maximumBytes: 256 * 1024 * 1024)
        private final class Entry {
            weak var session: SourceSession?
            init(_ session: SourceSession) { self.session = session }
        }
        private static let sessionLock = NSLock()
        private static var sessions: [UUID: Entry] = [:]
        private let id = UUID()
        private let lock = NSLock()
        private let clock: () -> TimeInterval
        private let makeSource: (Data, DecodeOptions) -> Source?
        private var key: NSData?
        private var cached: Source?
        private var expires: TimeInterval = 0
        private var lastUse: TimeInterval = 0
        private let expiryTimer: DispatchSourceTimer
        private(set) var creationCount = 0

        init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, makeSource: @escaping (Data, DecodeOptions) -> Source? = { Source(data: $0, options: $1) }) {
            self.clock = clock
            self.makeSource = makeSource
            expiryTimer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            expiryTimer.schedule(deadline: .distantFuture)
            expiryTimer.setEventHandler { [weak self] in self?.clear() }
            expiryTimer.resume()
            Self.sessionLock.lock()
            Self.sessions[id] = Entry(self)
            Self.sessionLock.unlock()
        }

        deinit {
            expiryTimer.cancel()
            Self.sessionLock.lock()
            Self.sessions.removeValue(forKey: id)
            Self.sessionLock.unlock()
            Self.gifAdmission.removeWaiter(id)
            Self.webPAdmission.removeWaiter(id)
        }

        var decodedWebPFrameCount: Int {
            lock.lock()
            let source = cached
            lock.unlock()
            guard let source = source else { return 0 }
            source.lock.lock()
            defer { source.lock.unlock() }
            return Int(source.webP?.decodedFrameCount ?? 0)
        }

        private func clear() {
            lock.lock()
            if clock() >= expires {
                key = nil
                cached = nil
            }
            lock.unlock()
        }

        private func touch(_ source: Source) {
            lastUse = clock()
            let lifetime: TimeInterval = source.webP.map { $0.frameCount == 1 ? 1 : 5 } ?? 120
            expires = lastUse + lifetime
            expiryTimer.schedule(deadline: .now() + lifetime)
        }

        private static func evictWebPSession(excluding id: UUID) -> Bool {
            guard sessionLock.try() else { return false }
            let entries = Array(sessions.values)
            sessionLock.unlock()
            let candidates = entries.compactMap { entry -> (SourceSession, Source, TimeInterval)? in
                guard let session = entry.session, session.id != id, session.lock.try() else { return nil }
                defer { session.lock.unlock() }
                guard let source = session.cached, let webP = source.webP,
                      webP.frameCount == 1 || session.clock() - session.lastUse >= 1 else { return nil }
                return (session, source, session.lastUse)
            }.sorted { $0.2 < $1.2 }
            for (session, source, lastUse) in candidates {
                guard session.lock.try() else { continue }
                defer { session.lock.unlock() }
                guard session.cached === source, session.lastUse == lastUse, source.lock.try() else { continue }
                session.cached = nil
                session.key = nil
                session.expiryTimer.schedule(deadline: .distantFuture)
                source.lock.unlock()
                return true
            }
            return false
        }

        fileprivate func source(data: Data, options: DecodeOptions) -> Lookup {
            guard lock.try() else { return .busy }
            defer { lock.unlock() }
            if clock() >= expires {
                cached = nil
                key = nil
            }
            if !options.incremental, let cached = cached, key?.isEqual(to: data) == true {
                touch(cached)
                return .ready(cached)
            }
            guard let made = makeSource(data, options) else { return .invalid }
            creationCount += 1
            let width: Int
            let height: Int
            let admission: ImageDecodeServiceAdmission
            if options.webPSession, let webP = made.webP {
                width = Int(webP.width)
                height = Int(webP.height)
                admission = Self.webPAdmission
            } else if options.gifSession, let imageIO = made.imageIO,
                      CGImageSourceGetType(imageIO) as String? == "com.compuserve.gif",
                      let raw = CGImageSourceCopyPropertiesAtIndex(imageIO, 0, nil) as? [String: Any],
                      let w = raw[kCGImagePropertyPixelWidth as String] as? Int,
                      let h = raw[kCGImagePropertyPixelHeight as String] as? Int,
                      ImageDecodeLimits.validFrameCount(CGImageSourceGetCount(imageIO)) {
                width = w
                height = h
                admission = Self.gifAdmission
                made.retainsGIFCompositor = true
            } else {
                return .invalid
            }
            guard ImageDecodeLimits.validOutput(width: width, height: height) else { return .invalid }
            let bytes = data.count * 9 + 65536 + width * height * 12
            guard bytes <= 256 * 1024 * 1024 else { return .invalid }
            cached = nil
            key = nil
            func reserve() -> [ImageDecodeServiceAdmission.Ticket]? {
                guard let ticket = admission.reserve(owner: id, bytes: 1), let memory = Self.memory.reserve(bytes: bytes) else { return nil }
                return [ticket, memory]
            }
            var retention = reserve()
            while retention == nil, options.webPSession, Self.evictWebPSession(excluding: id) { retention = reserve() }
            guard let retention = retention else { return .busy }
            made.retention = retention
            key = data as NSData
            cached = made
            touch(made)
            return .ready(made)
        }
    }

    private static let sources = ImageDecodeCache<NSData, Source>(maximumCost: 32 * 1024 * 1024, maximumCount: 16, maximumAge: 120)

    public static func decode(_ data: Data, options: ImageDecodeOptions = ImageDecodeOptions()) -> (IOSurface?, Data?, NSDictionary)? {
        guard !data.isEmpty, data.count <= ImageDecodeLimits.maximumInputBytes, let options = DecodeOptions(options.dictionary) else { return nil }
        return decode(data, options: options)
    }

    static func decode(_ encodedData: Data, options: DecodeOptions, session: SourceSession? = nil, retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)? = nil) -> (IOSurface?, Data?, NSDictionary)? {
        let workingSet = ImageDecodeWorkingSet()
        defer { withExtendedLifetime(workingSet) {} }
        do {
            return try autoreleasepool {
                try decode(encodedData, options: options, session: session, workingSet: workingSet, retainOutput: retainOutput)
            }
        } catch ImageDecodeWorkingSet.Failure.busy {
            return (nil, nil, ["status": "busy"])
        } catch {
            return nil
        }
    }

    private static func decode(_ encodedData: Data, options: DecodeOptions, session: SourceSession?, workingSet: ImageDecodeWorkingSet, retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)?) throws -> (IOSurface?, Data?, NSDictionary)? {
        let pluginImageType = options.format.pluginImageType
        if pluginImageType != nil, !options.format.permitsPluginImageData(encodedData) { return nil }
        let compressed = options.format != .stickerThumbnail && encodedData.starts(with: [0x1f, 0x8b])
        let raster = options.format == .automatic || options.format == .webP || pluginImageType != nil
        let initialBytes = encodedData.count + options.slotBytes + (options.displayColorSpace?.profile.count ?? 0)
        let parserBytes = ImageDecodeWorkingSet.hasRasterHeader(encodedData) ? 65536 : encodedData.count * 8 + 65536
        try workingSet.reserve(initialBytes + (compressed ? 8 * 1024 * 1024 : (raster ? parserBytes : 0)))
        let data: Data
        if compressed {
            guard let inflated = NativeBoundedInflate.decompress(encodedData, format: .gzip, maximumOutputSize: 8 * 1024 * 1024) else { return nil }
            data = inflated
        } else {
            data = encodedData
        }
        switch options.format {
        case .stickerThumbnail:
            guard let svgData = ImageDecodeCoreDecoder.stickerThumbnailSVG(data: data, width: options.size.width, height: options.size.height, stickerSide: options.stickerSide) else { return nil }
            return try self.svg(svgData, options: options, workingSet: workingSet, retainOutput: retainOutput)
        case .svg, .svgNano, .svgPrepared, .svgSlots:
            return try svg(data, options: options, workingSet: workingSet, retainOutput: retainOutput)
        case .pluginJPEG where options.probe && options.index == 0:
            guard let jpeg = ImageDecodeJPEGProbe(data: data, allowPartial: options.incremental),
                  max(jpeg.width, jpeg.height) <= ImageDecodeLimits.maximumPluginImageSide else { return nil }
            let properties: [String: Any] = [
                kCGImagePropertyPixelWidth as String: jpeg.width,
                kCGImagePropertyPixelHeight as String: jpeg.height,
                kCGImagePropertyOrientation as String: jpeg.orientation,
                kCGImagePropertyDepth as String: jpeg.bitsPerComponent,
            ]
            return (nil, nil, Self.metadata(width: jpeg.width, height: jpeg.height, count: 1, orientation: jpeg.orientation, type: "public.jpeg", properties: properties) as NSDictionary)
        case .automatic, .webP, .pluginPNG, .pluginJPEG:
            break
        }
        if compressed { try workingSet.reserve(data.count * 8 + 65536) }
        let key = data as NSData
        let source: Source
        if !options.incremental, !options.gifSession, !options.webPSession, let cached = sources.value(forKey: key) {
            source = cached
        } else {
            let made: Source
            if (options.gifSession || options.webPSession), let session = session {
                switch session.source(data: data, options: options) {
                case let .ready(value): made = value
                case .busy: return (nil, nil, ["status": "busy"])
                case .invalid: return nil
                }
            } else {
                guard let value = Source(data: data, options: options) else { return nil }
                made = value
            }
            source = made
            if let webP = made.webP {
                guard ImageDecodeLimits.validOutput(width: Int(webP.width), height: Int(webP.height)) else { return nil }
                let cost = data.count * 9 + 65536 + Int(webP.width) * Int(webP.height) * 12
                if !options.incremental && !options.gifSession && !options.webPSession { sources.insert(made, forKey: key, cost: cost) }
            }
        }
        guard source.lock.try() || source.lock.lock(before: Date(timeIntervalSinceNow: 0.25)) else { return (nil, nil, ["status": "busy"]) }
        defer { source.lock.unlock() }
        if let webP = source.webP { return try webPImage(webP, options: options, workingSet: workingSet, retainOutput: retainOutput) }
        guard let imageIO = source.imageIO else { return nil }
        let sourceType = CGImageSourceGetType(imageIO) as String?
        if let pluginImageType, sourceType != pluginImageType || CGImageSourceGetCount(imageIO) != 1 || CGImageSourceGetStatus(imageIO) != .statusComplete {
            return nil
        }
        if !compressed {
            try workingSet.reserve(max(0, ImageDecodeWorkingSet.parserBytes(inputBytes: data.count, type: sourceType) - parserBytes))
        }
        if sourceType == "com.adobe.pdf" {
            return try pdf(data, options: options, workingSet: workingSet, retainOutput: retainOutput)
        }
        let count = CGImageSourceGetCount(imageIO)
        guard ImageDecodeLimits.validFrame(options.index, count: count),
              let raw = CGImageSourceCopyPropertiesAtIndex(imageIO, options.index, nil) as? [String: Any],
              let width = raw[kCGImagePropertyPixelWidth as String] as? Int, let height = raw[kCGImagePropertyPixelHeight as String] as? Int,
              let requestedMaximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: options.maximum) else { return nil }
        if pluginImageType != nil, max(width, height) > ImageDecodeLimits.maximumPluginImageSide { return nil }
        let orientation = (raw[kCGImagePropertyOrientation as String] as? Int) ?? 1
        var metadata = Self.metadata(width: width, height: height, count: count, orientation: orientation, type: sourceType, properties: ImageDecodeLimits.filteredProperties(raw, skippingInvalidProperties: true) ?? [:])
        if options.probe { return (nil, nil, metadata as NSDictionary) }
        let depth = (raw[kCGImagePropertyDepth as String] as? Int) ?? 16
        guard (1 ... 32).contains(depth) else { return nil }
        let thumbnail = options.thumbnail || max(width, height) > options.maximum || !ImageDecodeLimits.validOutput(width: width, height: height)
        let bytesPerPixel = options.preserveSourceColorSpace ? 8 : 4
        var maximum = requestedMaximum
        var reservedRasterBytes = ImageDecodeWorkingSet.imageIOBytes(width: width, height: height, maximum: maximum, thumbnail: thumbnail, bitsPerComponent: depth, type: sourceType)
        if thumbnail, ImageDecodeWorkingSet.supportsImageIOSubsampling(type: sourceType), ImageDecodeWorkingSet.subsampleFactor(width: width, height: height, maximum: maximum) == 1,
           reservedRasterBytes + outputBytes(width: width, height: height, maximum: maximum, bytesPerPixel: bytesPerPixel) > ImageDecodeWorkingSet.maximumBytes - workingSet.bytes {
            maximum = max(1, min(maximum, max(width, height) / 2))
            reservedRasterBytes = ImageDecodeWorkingSet.imageIOBytes(width: width, height: height, maximum: maximum, thumbnail: thumbnail, bitsPerComponent: depth, type: sourceType)
        }
        try workingSet.reserve(reservedRasterBytes + outputBytes(width: width, height: height, maximum: maximum, bytesPerPixel: bytesPerPixel))
        defer {
            if source.retainsGIFCompositor {
                if let previous = source.previousGIFFrame, previous != options.index { CGImageSourceRemoveCacheAtIndex(imageIO, previous) }
                source.previousGIFFrame = options.index
            } else {
                CGImageSourceRemoveCacheAtIndex(imageIO, options.index)
            }
        }
        let image: CGImage?
        if thumbnail {
            var settings: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: options.transform, kCGImageSourceThumbnailMaxPixelSize: maximum, kCGImageSourceShouldCache: source.retainsGIFCompositor]
            let factor = ImageDecodeWorkingSet.subsampleFactor(width: width, height: height, maximum: maximum)
            if factor > 1, ImageDecodeWorkingSet.supportsImageIOSubsampling(type: sourceType) { settings[kCGImageSourceSubsampleFactor] = factor }
            image = CGImageSourceCreateThumbnailAtIndex(imageIO, options.index, settings as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(imageIO, options.index, [kCGImageSourceShouldCache: source.retainsGIFCompositor] as CFDictionary)
        }
        guard let image = image, !thumbnail || (image.width <= maximum && image.height <= maximum), image.bitsPerComponent <= 32 else { return nil }
        let actualRasterBytes = ImageDecodeWorkingSet.rasterBytes(width: image.width, height: image.height, webP: false, bitsPerComponent: image.bitsPerComponent)
        try workingSet.reserve(max(0, actualRasterBytes - reservedRasterBytes))
        metadata["orientation"] = orientation
        return render(image, options: options, metadata: metadata, retainOutput: retainOutput)
    }

    private static func pdf(_ data: Data, options: DecodeOptions, workingSet: ImageDecodeWorkingSet, retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)?) throws -> (IOSurface?, Data?, NSDictionary)? {
        let resources = try ImageDecodePDFResources(data: data, workingSet: workingSet)
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider), document.isUnlocked,
              ImageDecodeLimits.validFrame(options.index, count: document.numberOfPages),
              let page = document.page(at: options.index + 1) else { return nil }
        let box = page.getBoxRect(.cropBox).intersection(page.getBoxRect(.mediaBox))
        guard [box.minX, box.minY, box.width, box.height].allSatisfy({ $0.isFinite }),
              box.width > 0, box.height > 0, box.width <= 65536, box.height <= 65536,
              page.rotationAngle % 90 == 0 else { return nil }
        let rotated = page.rotationAngle % 180 != 0
        let width = max(1, Int((rotated ? box.height : box.width).rounded())), height = max(1, Int((rotated ? box.width : box.height).rounded()))
        let colorSpace: ImageDecodeNamedColorSpace = options.preserveSourceColorSpace ? .extendedLinearSRGB : .sRGB
        guard let maximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: options.maximum, bytesPerPixel: colorSpace.bytesPerPixel) else { return nil }
        let properties: [String: Any] = [kCGImagePropertyPixelWidth as String: width, kCGImagePropertyPixelHeight as String: height]
        let metadata = Self.metadata(width: width, height: height, count: document.numberOfPages, type: "com.adobe.pdf", properties: properties)
        if options.probe { return (nil, nil, metadata as NSDictionary) }
        let ratio = min(1, Double(maximum) / Double(max(width, height)))
        let rasterWidth = max(1, Int(Double(width) * ratio)), rasterHeight = max(1, Int(Double(height) * ratio))
        let rowBytes = ImageDecodeLimits.bytesPerRow(width: rasterWidth, bytesPerPixel: colorSpace.bytesPerPixel)
        try workingSet.reserve(rowBytes * rasterHeight * 2 + outputBytes(width: width, height: height, maximum: maximum, bytesPerPixel: colorSpace.bytesPerPixel))
        try resources.reserve(page: page)
        guard let context = CGContext(data: nil, width: rasterWidth, height: rasterHeight, bitsPerComponent: colorSpace.bitsPerComponent, bytesPerRow: rowBytes, space: colorSpace.colorSpace, bitmapInfo: colorSpace.bitmapInfo) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: rasterWidth, height: rasterHeight)
        context.clear(bounds)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { return nil }
        return render(image, options: options, metadata: metadata, retainOutput: retainOutput)
    }

    private static func metadata(width: Int, height: Int, count: Int = 1, orientation: Int = 1, type: String?, properties: [String: Any]) -> [String: Any] {
        var metadata: [String: Any] = ["width": width, "height": height, "count": count, "orientation": min(8, max(1, orientation)), "properties": properties]
        if let type = type { metadata["type"] = type }
        return metadata
    }

    private static func webPImage(_ decoder: ImageDecodeWebP, options: DecodeOptions, workingSet: ImageDecodeWorkingSet, retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)?) throws -> (IOSurface?, Data?, NSDictionary)? {
        let width = Int(decoder.width), height = Int(decoder.height), count = Int(decoder.frameCount)
        guard ImageDecodeLimits.validOutput(width: width, height: height), ImageDecodeLimits.validFrame(options.index, count: count) else { return nil }
        let properties: [String: Any] = [kCGImagePropertyPixelWidth as String: width, kCGImagePropertyPixelHeight as String: height, "duration": decoder.frameDuration(at: UInt(options.index))]
        let metadata = Self.metadata(width: width, height: height, count: count, type: "org.webmproject.webp", properties: properties)
        if options.probe { return (nil, nil, metadata as NSDictionary) }
        try workingSet.reserve(ImageDecodeWorkingSet.rasterBytes(width: width, height: height, webP: true) + outputBytes(width: width, height: height, maximum: options.maximum, bytesPerPixel: options.preserveSourceColorSpace ? 8 : 4))
        guard let image = decoder.createFrame(at: UInt(options.index)) else { return nil }
        return render(image, options: options, metadata: metadata, retainOutput: retainOutput)
    }

    private static func svg(_ data: Data, options: DecodeOptions, workingSet: ImageDecodeWorkingSet, retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)?) throws -> (IOSurface?, Data?, NSDictionary)? {
        let width = Int(ceil(options.size.width * options.scale)), height = Int(ceil(options.size.height * options.scale))
        guard ImageDecodeLimits.validOutput(width: width, height: height), data.count <= 16 * 1024 * 1024 else { return nil }
        let parserBytes = ImageDecodeWorkingSet.svgParserBytes(inputBytes: data.count)
        try workingSet.reserve(parserBytes * 2 + width * height * 8 + outputBytes(width: width, height: height, maximum: options.maximum, bytesPerPixel: options.preserveSourceColorSpace ? 8 : 4) + options.slotBytes)
        SvgSetWorkingMemoryLimit(UInt(parserBytes))
        defer { SvgSetWorkingMemoryLimit(0) }
        if options.format != .svgPrepared {
            guard validSVGText(data) else { return nil }
        }
        if options.format == .svgSlots {
            guard let values = svgSlotsDataFromSVG(data, options.size) as? [String: Any], let filtered = ImageDecodeLimits.filteredProperties(values) else { return nil }
            return (nil, nil, metadata(width: width, height: height, type: "public.svg-image", properties: filtered) as NSDictionary)
        }
        let image: CGImage?
        switch options.format {
        case .svgNano:
            let slots: [[AnyHashable: Any]] = options.slots.compactMap { value in
                guard let data = value["pixels"] as? Data, let width = value["width"] as? Int, let height = value["height"] as? Int, let provider = CGDataProvider(data: data as CFData), let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: ImageDecodeLimits.colorSpace, bitmapInfo: CGBitmapInfo(rawValue: ImageDecodeLimits.bitmapInfo), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
                return ["cgImage": image, "pattern": value["pattern"] as? Bool ?? false]
            }
            image = createSvgImageNano(data, CGSize(width: width, height: height), slots)
        case .svgPrepared:
            guard validPreparedSVG(data) else { return nil }
            image = createPreparedSvgImage(data, options.size, options.background, CGFloat(options.scale))
        default:
            image = createSvgImage(data, options.size, options.background, options.foreground, CGFloat(options.scale), options.opaque)
        }
        guard let image = image, !SvgWorkingMemoryLimitExceeded() else { return nil }
        return render(image, options: options, metadata: metadata(width: width, height: height, type: "public.svg-image", properties: [:]), retainOutput: retainOutput)
    }

    static func validSVGText(_ data: Data) -> Bool {
        return ImageDecodeCoreDecoder.validSVGText(data)
    }

    static func validPreparedSVG(_ data: Data) -> Bool {
        return ImageDecodeCoreDecoder.validPreparedSVG(data)
    }

    private static func outputBytes(width: Int, height: Int, maximum: Int, bytesPerPixel: Int) -> Int {
        return ImageDecodeCoreDecoder.outputBytes(width: width, height: height, maximum: maximum, bytesPerPixel: bytesPerPixel) { width, bytesPerPixel in
            ImageDecodeLimits.bytesPerRow(width: width, bytesPerPixel: bytesPerPixel)
        }
    }

    private static func output(_ pixels: (IOSurface?, Data?, Int, Int, Int), metadata: [String: Any]) -> (IOSurface?, Data?, NSDictionary) {
        var metadata = metadata
        metadata["pixelWidth"] = pixels.2
        metadata["pixelHeight"] = pixels.3
        metadata["rowBytes"] = pixels.4
        return (pixels.0, pixels.1, metadata as NSDictionary)
    }

    private static func render(_ image: CGImage, options: DecodeOptions, metadata: [String: Any], retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)?) -> (IOSurface?, Data?, NSDictionary)? {
        let namedColorSpace = options.preserveSourceColorSpace ? ImageDecodeNamedColorSpace.preserving(image.colorSpace) : nil
        let preserveEightBits = options.preserveSourceBitDepth && image.bitsPerComponent <= 8 && namedColorSpace != .extendedLinearSRGB
        let bytesPerPixel = preserveEightBits ? 4 : (namedColorSpace?.bytesPerPixel ?? 4)
        guard let maximum = ImageDecodeLimits.thumbnailMaximum(width: image.width, height: image.height, requested: options.maximum, bytesPerPixel: bytesPerPixel) else { return nil }
        let ratio = min(1, Double(maximum) / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * ratio)), height = max(1, Int(Double(image.height) * ratio))
        guard ImageDecodeLimits.validOutput(width: width, height: height, bytesPerPixel: bytesPerPixel) else { return nil }
        let rowBytes = ImageDecodeLimits.bytesPerRow(width: width, bytesPerPixel: bytesPerPixel)
        guard rowBytes * height <= ImageDecodeLimits.maximumOutputBytes else { return nil }
        guard let ticket = outputBudget.reserve(bytes: rowBytes * height) else { return (nil, nil, ["status": "busy"]) }
        defer { withExtendedLifetime(ticket) {} }
        let colorSpace = namedColorSpace?.colorSpace ?? options.displayColorSpace?.colorSpace ?? ImageDecodeLimits.colorSpace
        guard let pixels = pixels(image, width: width, height: height, colorSpace: colorSpace, namedColorSpace: preserveEightBits ? nil : namedColorSpace) else { return nil }
        retainOutput?(ticket)
        var metadata = metadata
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            metadata["opaque"] = true
        default:
            metadata["opaque"] = false
        }
        if let namedColorSpace = namedColorSpace {
            metadata["namedColorSpace"] = namedColorSpace.rawValue
            if preserveEightBits { metadata["sourceBitsPerComponent"] = 8 }
        }
        if let displayColorSpace = options.displayColorSpace { metadata["colorSpace"] = displayColorSpace.profile }
        return output(pixels, metadata: metadata)
    }

    private static func pixels(_ image: CGImage, width: Int, height: Int, colorSpace: CGColorSpace, namedColorSpace: ImageDecodeNamedColorSpace?) -> (IOSurface?, Data?, Int, Int, Int)? {
        let bytesPerPixel = namedColorSpace?.bytesPerPixel ?? 4
        let rowBytes = ImageDecodeLimits.bytesPerRow(width: width, bytesPerPixel: bytesPerPixel)
        let staged = namedColorSpace == nil ? ImageDecodeDisplayConversion.converter(source: image, destination: colorSpace) : nil
        let conversion = staged?.converter
        let drawSpace = staged?.source ?? colorSpace
        if bytesPerPixel == 4, surfacesAvailable, let surface = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .bytesPerRow: rowBytes, .pixelFormat: 0x42475241]), ImageDecodeLimits.validSurface(surface), surface.lock(options: [], seed: nil) == kIOReturnSuccess {
            defer { surface.unlock(options: [], seed: nil) }
            func draw(_ space: CGColorSpace, convertingWith converter: vImageConverter?) -> Bool {
                guard let context = SurfaceBytes.context(surface, width: width, height: height, bytesPerRow: surface.bytesPerRow, space: space, bitmapInfo: ImageDecodeLimits.bitmapInfo) else { return false }
                context.setBlendMode(.copy)
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                guard let converter else { return true }
                return ImageDecodeDisplayConversion.convert(converter, context: context)
            }
            if let conversion, draw(drawSpace, convertingWith: conversion) {
                return (surface, nil, width, height, surface.bytesPerRow)
            }
            if conversion != nil {
                SurfaceBytes.zero(surface)
            }
            guard draw(colorSpace, convertingWith: nil) else { return nil }
            return (surface, nil, width, height, surface.bytesPerRow)
        }
        guard height > 0, rowBytes <= ImageDecodeLimits.maximumOutputBytes / height else { return nil }
        func render(_ space: CGColorSpace, convertingWith converter: vImageConverter?) -> Data? {
            HeapBytes.render(width: width, height: height, bitsPerComponent: namedColorSpace?.bitsPerComponent ?? 8, bytesPerRow: rowBytes, space: space, bitmapInfo: namedColorSpace?.bitmapInfo ?? ImageDecodeLimits.bitmapInfo, limit: ImageDecodeLimits.maximumOutputBytes) { context in
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                guard let converter else { return true }
                return ImageDecodeDisplayConversion.convert(converter, context: context)
            }
        }
        guard let pixels = conversion.flatMap({ render(drawSpace, convertingWith: $0) }) ?? render(colorSpace, convertingWith: nil), pixels.count == rowBytes * height else { return nil }
        return (nil, pixels, width, height, rowBytes)
    }

}

enum ImageDecodeDisplayConversion {
    private static let lock = NSLock()
    private static var converters: [(source: CGColorSpace, destination: CGColorSpace, converter: vImageConverter)] = []

    static func converter(source image: CGImage, destination: CGColorSpace) -> (source: CGColorSpace, converter: vImageConverter)? {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            break
        default:
            return nil
        }
        guard image.bitsPerComponent == 8, let source = image.colorSpace, convertible(source), convertible(destination), !CFEqual(source, destination) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let cached = converters.first(where: { CFEqual($0.source, source) && CFEqual($0.destination, destination) }) {
            return (cached.source, cached.converter)
        }
        guard let converter = ImageDecodeCreateDisplayConverter(source, destination) else { return nil }
        if converters.count >= 8 { converters.removeFirst() }
        converters.append((source, destination, converter))
        return (source, converter)
    }

    private static func convertible(_ space: CGColorSpace) -> Bool {
        if #available(macOS 11.0, *), CGColorSpaceUsesITUR_2100TF(space) {
            return false
        }
        return space.model == .rgb && space.numberOfComponents == 3 && !CGColorSpaceUsesExtendedRange(space)
    }

    static func convert(_ converter: vImageConverter, context: CGContext) -> Bool {
        ImageDecodeConvertBitmapContextInPlace(converter, context)
    }
}
