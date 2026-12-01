import AppKit
import ImageIO
import Darwin
import QuartzCore
import ImageDecodeXPC
import ImageDecodeServer
import IOSurface
import libwebp
import Svg
import SwiftSignalKit
import ProductionAdapter

setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments
func arg(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
let fixtures = URL(fileURLWithPath: arg("--fixtures") ?? "fixtures")
let mode = arg("--mode") ?? "service"
let anonymous = args.contains("--anonymous")
let samples = Int(arg("--samples") ?? "20")!
precondition(samples > 0 && samples <= 10_000)
precondition(!args.contains("--prepare-display") || !args.contains("--assert-budgets"), "--prepare-display is diagnostic only and cannot assert production budgets")
let launchTime = DispatchTime.now().uptimeNanoseconds
func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000 }

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

func jpeg(_ image: CGImage, quality: Double = 0.85) -> Data {
    let data = NSMutableData()
    let d = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    precondition(CGImageDestinationFinalize(d))
    return data as Data
}

func render(_ image: CGImage, crop: CGRect? = nil, width: Int, height: Int, circle: Bool = false) -> CGImage {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: bitmapInfo)!
    ctx.interpolationQuality = .high
    if circle { ctx.addEllipse(in: CGRect(x: 8, y: 8, width: width - 16, height: height - 16)); ctx.clip() }
    let src = crop.flatMap { image.cropping(to: $0) } ?? image
    ctx.draw(src, in: CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()!
}

func loadImage(_ path: String) -> CGImage {
    let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
    return CGImageSourceCreateImageAtIndex(s, 0, nil)!
}

func generate() {
    try? FileManager.default.createDirectory(at: fixtures, withIntermediateDirectories: true)
    let root = "/Library/User Pictures"
    var people: [String] = []
    for dir in (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [] {
        for f in (try? FileManager.default.contentsOfDirectory(atPath: root + "/" + dir)) ?? [] where f.hasSuffix(".heic") { people.append(root + "/" + dir + "/" + f) }
    }
    people.sort()
    for (i, p) in people.enumerated() {
        let img = loadImage(p)
        try! jpeg(render(img, width: 64, height: 64), quality: 0.8).write(to: fixtures.appendingPathComponent("av64_\(i).jpg"))
        try! jpeg(render(img, width: 160, height: 160), quality: 0.8).write(to: fixtures.appendingPathComponent("av160_\(i).jpg"))
        let sticker = render(img, width: 512, height: 512, circle: true)
        if i < 24 { try! convertToWebP(sticker, 0.8)!.write(to: fixtures.appendingPathComponent("st512_\(i).webp")) }
    }
    let sonoma = loadImage("/System/Library/Desktop Pictures/Sonoma.heic")
    let w = sonoma.width, h = sonoma.height
    for i in 0 ..< 24 {
        let cw = w / 2 + (i % 4) * w / 10, ch = cw * 3 / 4
        let x = (i * 397) % max(1, w - cw), y = (i * 211) % max(1, h - ch)
        let crop = CGRect(x: x, y: y, width: cw, height: ch)
        try! jpeg(render(sonoma, crop: crop, width: 320, height: 240), quality: 0.8).write(to: fixtures.appendingPathComponent("th320_\(i).jpg"))
        if i < 12 {
            try! jpeg(render(sonoma, crop: crop, width: 1280, height: 960)).write(to: fixtures.appendingPathComponent("ph1280_\(i).jpg"))
            try! jpeg(render(sonoma, crop: crop, width: 2560, height: 1920)).write(to: fixtures.appendingPathComponent("ph2560_\(i).jpg"))
        }
    }
    for (i, p) in people.enumerated() where i < 24 {
        try! jpeg(render(loadImage(p), width: 320, height: 320), quality: 0.8).write(to: fixtures.appendingPathComponent("th320_\(24 + i).jpg"))
    }
    var svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 720 1280\" width=\"720\" height=\"1280\">"
    var seed: UInt64 = 7
    func rnd(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
    for _ in 0 ..< 700 {
        let x = rnd(720), y = rnd(1280), s = 8 + rnd(28), r = rnd(360)
        switch rnd(4) {
        case 0: svg += "<circle cx=\"\(x)\" cy=\"\(y)\" r=\"\(s / 2)\" fill=\"none\" stroke=\"#000\" stroke-width=\"2\"/>"
        case 1: svg += "<path transform=\"translate(\(x) \(y)) rotate(\(r))\" d=\"M0 -\(s) L\(s / 3) -\(s / 3) L\(s) 0 L\(s / 3) \(s / 3) L0 \(s) L-\(s / 3) \(s / 3) L-\(s) 0 L-\(s / 3) -\(s / 3) Z\" fill=\"#000\"/>"
        case 2: svg += "<rect transform=\"rotate(\(r) \(x) \(y))\" x=\"\(x)\" y=\"\(y)\" width=\"\(s)\" height=\"\(s * 2 / 3)\" rx=\"4\" fill=\"none\" stroke=\"#000\" stroke-width=\"1.5\"/>"
        default: svg += "<path transform=\"translate(\(x) \(y)) rotate(\(r))\" d=\"M0 0 C\(s) -\(s) \(2 * s) \(s) \(3 * s) 0 S\(5 * s) -\(s) \(6 * s / 2) \(s)\" fill=\"none\" stroke=\"#000\" stroke-width=\"2\" stroke-linecap=\"round\"/>"
        }
    }
    svg += "</svg>"
    try! svg.data(using: .utf8)!.write(to: fixtures.appendingPathComponent("pattern.svg"))
    print("generated people=\(people.count)")
}

if mode == "gen" { generate(); exit(0) }

enum Kind { case jpeg, webp, svg }
struct Item { let data: Data; let side: Int; let kind: Kind; let name: String }

func files(_ prefix: String) -> [Data] {
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: fixtures.path)) ?? []).filter { $0.hasPrefix(prefix + "_") }.sorted()
    return names.map { try! Data(contentsOf: fixtures.appendingPathComponent($0)) }
}
let av64 = files("av64"), av160 = files("av160"), th320 = files("th320"), ph1280 = files("ph1280"), ph2560 = files("ph2560"), st512 = files("st512")
let pattern = try! Data(contentsOf: fixtures.appendingPathComponent("pattern.svg"))
precondition([av64, av160, th320, ph1280, ph2560, st512].allSatisfy { !$0.isEmpty }, "fixtures are incomplete")
var uniqueCounter: UInt32 = 0
func unique(_ data: Data) -> Data {
    uniqueCounter &+= 1
    var d = data
    var tag = uniqueCounter ^ UInt32(truncatingIfNeeded: launchTime)
    d.append(Data(bytes: &tag, count: 4))
    return d
}
func item(_ pool: [Data], _ i: Int, side: Int, kind: Kind = .jpeg, name: String, distinct: Bool = true) -> Item {
    let d = pool[i % pool.count]
    return Item(data: kind == .jpeg && distinct ? unique(d) : d, side: side, kind: kind, name: name)
}

func redraw(_ image: CGImage, maximum: Int) -> CGImage? {
    let ratio = min(1, Double(maximum) / Double(max(image.width, image.height)))
    let width = max(1, Int(Double(image.width) * ratio)), height = max(1, Int(Double(image.height) * ratio))
    guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: ImageDecodeLimits.bytesPerRow(width: width), space: displayColorSpace.colorSpace, bitmapInfo: bitmapInfo) else { return nil }
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()
}

func displayAvatar(_ image: CGImage, side: Int) -> CGImage? {
    guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: ImageDecodeLimits.bytesPerRow(width: side), space: displayColorSpace.colorSpace, bitmapInfo: bitmapInfo) else { return nil }
    let size = CGSize(width: side, height: side)
    context.clear(CGRect(origin: .zero, size: size))
    let startAngle = Float(2 * Double.pi) - Float(Double.pi / 2)
    let endAngle = Float(0) - Float(Double.pi / 2)
    context.addArc(center: CGPoint(x: size.width / 2, y: size.height / 2), radius: CGFloat(Float(size.width / 2)), startAngle: CGFloat(startAngle), endAngle: CGFloat(endAngle), clockwise: false)
    context.closePath()
    context.clip()
    context.interpolationQuality = .low
    context.draw(image, in: CGRect(origin: .zero, size: size))
    return context.makeImage()
}

func validateAvatar(_ image: CGImage) {
    precondition(image.width == 64 && image.height == 64)
    let data = image.dataProvider!.data!
    let bytes = CFDataGetBytePtr(data)!
    for (x, y) in [(0, 0), (63, 0), (0, 63), (63, 63)] {
        precondition(bytes[y * image.bytesPerRow + x * 4 + 3] == 0, "avatar corners must be transparent")
    }
    precondition(bytes[32 * image.bytesPerRow + 32 * 4 + 3] == 255, "avatar center must be opaque")
}

let svgSize = CGSize(width: 720, height: 1280)
func localDecode(_ item: Item) -> CGImage? {
    autoreleasepool {
        switch item.kind {
        case .jpeg:
            guard let s = CGImageSourceCreateWithData(item.data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let t = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: item.side, kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            return redraw(t, maximum: item.side)
        case .webp:
            guard let d = WebPImageDecoder(data: item.data, scale: 1), let f = d.frame(at: 0, decodeForDisplay: true), let c = f.image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            return redraw(c, maximum: item.side)
        case .svg:
            guard let i = drawSvgImage(item.data, svgSize, nil, nil, 2, false), let c = i.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            return redraw(c, maximum: item.side)
        }
    }
}

func options(_ item: Item) -> ImageDecodeOptions {
    var result: ImageDecodeOptions
    switch item.kind {
    case .jpeg: result = ImageDecodeOptions(maxPixelSize: item.side)
    case .webp: result = ImageDecodeOptions(maxPixelSize: item.side, format: .webP)
    case .svg:
        result = ImageDecodeOptions(maxPixelSize: item.side, format: .svg)
        result.size = svgSize
        result.scale = 2
    }
    return displayOptions(result)
}

func displayOptions(_ options: ImageDecodeOptions = ImageDecodeOptions()) -> ImageDecodeOptions {
    var result = options
    result.displayColorSpace = displayColorSpace
    return result
}

func validateDisplayImage(_ image: CGImage, variant: String, opaque: Bool, report: Bool) {
    let expectedSpace = displayColorSpace.colorSpace
    let matchingSpace: Bool
    if let actualSpace = image.colorSpace {
        if CFEqual(actualSpace, expectedSpace) {
            matchingSpace = true
        } else if let actualProfile = actualSpace.copyICCData(), let expectedProfile = expectedSpace.copyICCData() {
            matchingSpace = CFEqual(actualProfile, expectedProfile)
        } else {
            matchingSpace = false
        }
    } else {
        matchingSpace = false
    }
    precondition(matchingSpace, "output color space differs from the requested display: \(variant)")
    let expectedBitmapInfo = ImageDecodeLimits.imageBitmapInfo(opaque: opaque)
    precondition(image.bitsPerComponent == 8 && image.bitsPerPixel == 32 && image.bitmapInfo.rawValue == expectedBitmapInfo, "output BGRA layout or opacity differs: \(variant)")
    precondition(image.bytesPerRow == ImageDecodeLimits.bytesPerRow(width: image.width), "output row alignment differs from the local path: \(variant)")
    if report {
        let name = image.colorSpace?.name as String? ?? "unnamed"
        print("IMAGEFORMAT \(variant) colorSpace=\(name) matchesDisplay=yes bitsPerComponent=\(image.bitsPerComponent) bitsPerPixel=\(image.bitsPerPixel) bitmapInfo=\(image.bitmapInfo.rawValue) width=\(image.width) height=\(image.height) rowBytes=\(image.bytesPerRow) expectedRowBytes=\(ImageDecodeLimits.bytesPerRow(width: image.width))")
    }
}

var anonymousListener: NSXPCListener?
var anonymousService: ImageDecodeService?
let client: ImageDecodeClient
let productionClient: ImageDecodeClient
let transportDiagnostics = ImageDecodeDiagnostics()
if anonymous {
    let service = ImageDecodeService()
    service.requiresSandbox = false
    let listener = NSXPCListener.anonymous()
    listener.delegate = service
    listener.resume()
    anonymousService = service
    anonymousListener = listener
    let endpoint = listener.endpoint
    client = ImageDecodeClient(cachesResults: false, diagnostics: transportDiagnostics) { NSXPCConnection(listenerEndpoint: endpoint) }
    productionClient = ImageDecodeClient(diagnostics: transportDiagnostics) { NSXPCConnection(listenerEndpoint: endpoint) }
} else {
    client = ImageDecodeClient.shared.uncached(diagnostics: transportDiagnostics)
    productionClient = ImageDecodeClient(diagnostics: transportDiagnostics) { NSXPCConnection(serviceName: "ru.keepcoder.test.ImageDecodeLab") }
}
final class ClientLog {
    private let lock = NSLock()
    private var phase = "startup"
    private var deliberateCrashPID: pid_t?
    private var expectedFailures = 0
    private var unexpectedFailures = 0

    func setPhase(_ phase: String) {
        lock.lock()
        self.phase = phase
        lock.unlock()
    }

    func beginCrash(_ pid: pid_t) {
        lock.lock()
        deliberateCrashPID = pid
        lock.unlock()
    }

    func endCrash() {
        lock.lock()
        deliberateCrashPID = nil
        lock.unlock()
    }

    func record(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        let failure = message.contains("ImageDecodeService connection failed:")
        let expected = failure && deliberateCrashPID != nil
        if failure {
            if expected { expectedFailures += 1 } else { unexpectedFailures += 1 }
        }
        print("CLIENT phase=\(phase) expected=\(expected ? "yes" : "no") reason=\(expected ? "deliberate-SIGKILL" : "none") killedPid=\(deliberateCrashPID ?? 0) message=\(message)")
    }

    func report() {
        lock.lock()
        defer { lock.unlock() }
        print("CONNECTION errors expected=\(expectedFailures) unexpected=\(unexpectedFailures)")
        precondition(unexpectedFailures == 0, "unexpected ImageDecodeService connection failure")
    }
}
let clientLog = ClientLog()
client.log = { clientLog.record($0) }
productionClient.log = { clientLog.record($0) }
let localWorkers = OperationQueue(); localWorkers.maxConcurrentOperationCount = 4; localWorkers.qualityOfService = .userInitiated
let thumbWorkers = OperationQueue(); thumbWorkers.maxConcurrentOperationCount = 2; thumbWorkers.qualityOfService = .userInitiated
let avatarWorkers = OperationQueue(); avatarWorkers.maxConcurrentOperationCount = 5; avatarWorkers.qualityOfService = .userInitiated

var apiMax = 0.0, apiTotal = 0.0
func timedAPI(_ body: () -> Void) {
    let t0 = now(); body(); let d = now() - t0
    if Thread.isMainThread { apiMax = max(apiMax, d); apiTotal += d }
}
func apiReport() -> String { let s = String(format: "mainAPI max=%.3fms total=%.2fms", apiMax, apiTotal); apiMax = 0; apiTotal = 0; return s }
func decode(_ item: Item, local: Bool, queue: OperationQueue = localWorkers, completion: @escaping (CGImage?) -> Void) {
    timedAPI { decodeRaw(item, local: local, queue: queue, completion: completion) }
}
func decodeRaw(_ item: Item, local: Bool, queue: OperationQueue, completion: @escaping (CGImage?) -> Void) {
    if local {
        queue.addOperation { completion(localDecode(item)) }
    } else {
        client.decode(item.data, options: options(item)) { completion($0?.image) }
    }
}

func servicePid() -> pid_t? {
    guard mode != "local", !anonymous else { return nil }
    var pids = [pid_t](repeating: 0, count: 8192)
    let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    let me = Bundle.main.bundleURL.path
    var best: pid_t?
    for pid in pids.prefix(Int(max(0, n))) where pid > 0 {
        var buf = [CChar](repeating: 0, count: 4096)
        if proc_pidpath(pid, &buf, 4096) > 0 {
            let p = String(cString: buf)
            if p.hasPrefix(me) && p.contains("XPCServices/ImageDecodeService.xpc") { best = max(best ?? 0, pid) }
        }
    }
    return best
}

func footprintMB(_ pid: pid_t) -> Double {
    var info = rusage_info_v4()
    let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
    return r == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : -1
}

final class Sampler {
    let lock = NSLock()
    var lags: [Double] = []
    var hostPeak = 0.0, svcPeak = 0.0
    private var active = true
    var running: Bool {
        get { lock.lock(); defer { lock.unlock() }; return active }
        set { lock.lock(); active = newValue; lock.unlock() }
    }
    func start() {
        Thread.detachNewThread {
            let sem = DispatchSemaphore(value: 0)
            while self.running {
                let t0 = now()
                DispatchQueue.main.async {
                    let lag = now() - t0
                    self.lock.lock(); self.lags.append(lag); self.lock.unlock()
                    sem.signal()
                }
                sem.wait()
                usleep(2000)
            }
        }
        Thread.detachNewThread {
            var pid = servicePid()
            var n = 0
            while self.running {
                n += 1
                if n % 25 == 0 { pid = servicePid() }
                let h = footprintMB(getpid()), s = pid.map(footprintMB) ?? 0
                self.lock.lock(); self.hostPeak = max(self.hostPeak, h); self.svcPeak = max(self.svcPeak, s); self.lock.unlock()
                usleep(20_000)
            }
        }
    }
    func reset() { lock.lock(); lags.removeAll(); hostPeak = 0; svcPeak = 0; lock.unlock() }
    func report() -> String {
        lock.lock(); defer { lock.unlock() }
        let s = lags.sorted()
        guard !s.isEmpty else { return "mainLag n=0" }
        return String(format: "mainLag max=%.2fms p99=%.2fms n=%d | footprintPeak host=%.1fMB svc=%.1fMB", s.last!, s[min(s.count - 1, Int(Double(s.count) * 0.99))], s.count, hostPeak, svcPeak)
    }
}

func stats(_ v: [Double]) -> String {
    let s = v.sorted()
    return String(format: "p50=%.3fms p95=%.3fms max=%.3fms n=%d", s[s.count / 2], s[min(s.count - 1, Int(Double(s.count) * 0.95))], s.last!, s.count)
}

func memoryLine(_ label: String) {
    let s = servicePid()
    print(String(format: "MEM %@ host=%.1fMB svc=%.1fMB svcPid=%d", label, footprintMB(getpid()), s.map(footprintMB) ?? 0, s ?? 0))
}

func vmmapIOSurface(_ label: String) {
    for (who, pid) in [("host", getpid()), ("svc", servicePid() ?? 0)] where pid > 0 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/vmmap")
        p.arguments = ["--summary", "\(pid)"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
        try? p.run()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        let lines = out.split(separator: "\n").filter { $0.hasPrefix("IOSurface") || $0.hasPrefix("Physical footprint") || $0.hasPrefix("CG image") }
        print("VMMAP \(label) \(who): " + lines.map { $0.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ") }.joined(separator: " | "))
    }
}

final class MainActivity {
    private var startedObserver: CFRunLoopObserver?
    private var finishedObserver: CFRunLoopObserver?
    private var tailObserver: CFRunLoopObserver?
    private var exitStartedObserver: CFRunLoopObserver?
    private var exitFinishedObserver: CFRunLoopObserver?
    private var exitStarts: [Double] = []
    private var tailStarted: Double?
    private var started: Double?
    private(set) var maximum = 0.0
    private(set) var blocks = 0
    private(set) var publicationTurns = 0
    private(set) var publicationCount = 0
    private(set) var maximumPublicationsPerTurn = 0
    private var publicationsThisTurn = 0
    private var publicationTimeThisTurn = 0.0
    private(set) var publicationTimeMaximum = 0.0
    private(set) var publicationTimeTotal = 0.0
    private(set) var slowestTurnPublicationTime = 0.0
    private(set) var slowestTurnOtherTime = 0.0
    private(set) var observerTailMaximum = 0.0
    private(set) var exitObserverMaximum = 0.0
    private(set) var exitObserverTotal = 0.0
    private(set) var exitObserverCount = 0

    func published(_ duration: Double) {
        precondition(Thread.isMainThread)
        publicationsThisTurn += 1
        publicationCount += 1
        publicationTimeThisTurn += duration
        publicationTimeMaximum = max(publicationTimeMaximum, duration)
        publicationTimeTotal += duration
    }

    func start() {
        precondition(Thread.isMainThread)
        precondition(startedObserver == nil && finishedObserver == nil)
        startedObserver = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, CFIndex.min) { [weak self] _, _ in
            self?.started = now()
        }
        tailObserver = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.min + 1) { [weak self] _, _ in
            self?.tailStarted = now()
        }
        finishedObserver = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { [weak self] _, _ in
            guard let self = self else { return }
            if let start = self.started {
                let finished = now()
                let duration = finished - start
                if duration > self.maximum {
                    self.maximum = duration
                    self.slowestTurnPublicationTime = self.publicationTimeThisTurn
                    self.slowestTurnOtherTime = max(0, duration - self.publicationTimeThisTurn)
                }
                if let tailStarted = self.tailStarted {
                    self.observerTailMaximum = max(self.observerTailMaximum, finished - tailStarted)
                }
                self.tailStarted = nil
                self.publicationTimeThisTurn = 0
                self.blocks += 1
                self.started = nil
                if self.publicationsThisTurn > 0 {
                    self.publicationTurns += 1
                    self.maximumPublicationsPerTurn = max(self.maximumPublicationsPerTurn, self.publicationsThisTurn)
                    self.publicationsThisTurn = 0
                }
            }
        }
        exitStartedObserver = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.exit.rawValue, true, CFIndex.min) { [weak self] _, _ in
            self?.exitStarts.append(now())
        }
        exitFinishedObserver = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.exit.rawValue, true, CFIndex.max) { [weak self] _, _ in
            guard let self, let started = self.exitStarts.popLast() else { return }
            let duration = now() - started
            self.exitObserverMaximum = max(self.exitObserverMaximum, duration)
            self.exitObserverTotal += duration
            self.exitObserverCount += 1
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), startedObserver, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), finishedObserver, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), tailObserver, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), exitStartedObserver, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), exitFinishedObserver, .commonModes)
    }

    func reset() {
        precondition(Thread.isMainThread)
        maximum = 0
        blocks = 0
        publicationTurns = 0
        publicationCount = 0
        maximumPublicationsPerTurn = 0
        publicationsThisTurn = 0
        publicationTimeThisTurn = 0
        publicationTimeMaximum = 0
        publicationTimeTotal = 0
        slowestTurnPublicationTime = 0
        slowestTurnOtherTime = 0
        observerTailMaximum = 0
        exitObserverMaximum = 0
        exitObserverTotal = 0
        exitObserverCount = 0
        exitStarts.removeAll(keepingCapacity: true)
        tailStarted = nil
        started = now()
    }

    deinit {
        if let observer = startedObserver { CFRunLoopObserverInvalidate(observer) }
        if let observer = finishedObserver { CFRunLoopObserverInvalidate(observer) }
        if let observer = tailObserver { CFRunLoopObserverInvalidate(observer) }
        if let observer = exitStartedObserver { CFRunLoopObserverInvalidate(observer) }
        if let observer = exitFinishedObserver { CFRunLoopObserverInvalidate(observer) }
    }
}

let mainActivity = MainActivity()
var layers: [CALayer] = []
var window: NSWindow!

func runOnMainAndWait(_ body: @escaping (@escaping () -> Void) -> Void) {
    let sem = DispatchSemaphore(value: 0)
    DispatchQueue.main.async { body { sem.signal() } }
    sem.wait()
}

func show(_ image: CGImage?, _ index: Int) {
    let layer = layers[index % layers.count]
    let started = now()
    layer.contents = image
    mainActivity.published(now() - started)
}

func mixedSizeCheck() {
    let largeCount = 6
    var values = (0 ..< largeCount).map { (unique(ph2560[$0 % ph2560.count]), displayOptions()) }
    values += (0 ..< 60).map { (unique(av64[$0 % av64.count]), displayOptions()) }
    values.append((Data(), displayOptions()))
    let completed = DispatchSemaphore(value: 0)
    let lock = NSLock()
    var seen = Set<Int>()
    var nils = 0
    var firstSmall = 0.0
    var lastLarge = 0.0
    var largeAtFirstSmall = 0
    var largeFinished = 0
    let started = now()
    client.decodeBatch(values, onResult: { index, result in
        lock.lock()
        defer { lock.unlock() }
        precondition(seen.insert(index).inserted)
        if index == values.count - 1 {
            precondition(result == nil)
            nils += 1
        } else {
            precondition(result?.image != nil, "mixed-size valid request failed")
            if index < largeCount {
                largeFinished += 1
                lastLarge = now() - started
            } else if firstSmall == 0 {
                firstSmall = now() - started
                largeAtFirstSmall = largeFinished
            }
        }
    }, completion: { completed.signal() })
    precondition(completed.wait(timeout: .now() + 30) == .success)
    precondition(seen.count == values.count && nils == 1)
    print(String(format: "MIXED defaults=66 invalid=1 callbacks=%d firstSmall=%.3fms lastLarge=%.3fms largeFinishedAtFirstSmall=%d/%d", seen.count, firstSmall, lastLarge, largeAtFirstSmall, largeCount))
}

func checksum(_ image: CGImage) -> UInt64 {
    autoreleasepool {
        let bytes = image.dataProvider!.data! as Data
        return bytes.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
    }
}

func surfaceImages(count: Int) -> [CGImage] {
    let connection = NSXPCConnection(serviceName: "ru.keepcoder.test.ImageDecodeLab")
    connection.remoteObjectInterface = ImageDecodeLimits.interface()
    connection.resume()
    defer { connection.invalidate() }
    let proxy = connection.remoteObjectProxyWithErrorHandler { error in
        print("SURFACE RPC failed: \(error)")
    } as! ImageDecodeServiceXPC
    let checked = DispatchSemaphore(value: 0)
    proxy.ping { sandboxed in
        precondition(sandboxed, "signed service failed sandbox check")
        checked.signal()
    }
    precondition(checked.wait(timeout: .now() + 20) == .success)
    var images: [CGImage] = []
    for index in 0 ..< count {
        let completed = DispatchSemaphore(value: 0)
        var image: CGImage?
        proxy.decode(unique(ph2560[index % ph2560.count]), options: ImageDecodeOptions(maxPixelSize: 2560).dictionary, slot: -1) { surface, bytes, metadata in
            precondition(surface != nil && bytes == nil, "signed lab must use real IOSurface transport")
            image = metadata.flatMap { ImageDecodeResult(surface: surface, metadata: $0, maximumPixelSize: 2560)?.image }
            completed.signal()
        }
        precondition(completed.wait(timeout: .now() + 20) == .success && image != nil)
        images.append(image!)
    }
    return images
}

func serviceFrameworkCheck(_ phase: String) {
    guard let pid = servicePid() else { preconditionFailure("service pid unavailable") }
    let connection = NSXPCConnection(serviceName: "ru.keepcoder.test.ImageDecodeLab")
    connection.remoteObjectInterface = ImageDecodeLimits.interface()
    connection.resume()
    defer { connection.invalidate() }
    let completed = DispatchSemaphore(value: 0)
    var loadedImages: [String]?
    var appKitLoadBacktrace: [String] = []
    let proxy = connection.remoteObjectProxyWithErrorHandler { error in
        print("SERVICE framework inspection failed: \(error)")
        completed.signal()
    } as! ImageDecodeServiceXPC
    proxy.loadedFrameworks { paths, backtrace in
        loadedImages = paths
        appKitLoadBacktrace = backtrace
        completed.signal()
    }
    precondition(completed.wait(timeout: .now() + 20) == .success, "framework inspection timed out")
    guard let loadedImages else { preconditionFailure("framework inspection failed") }
    let appKitImages = loadedImages.filter { $0.contains("/AppKit.framework/") }
    let appKitLoaded = !appKitImages.isEmpty
    print("SERVICE frameworks AppKitLoaded=\(appKitLoaded ? "yes" : "no") pid=\(pid) phase=\(phase) source=dyld dyldImages=\(loadedImages.count)")
    for path in appKitImages { print("SERVICE AppKit image: \(path)") }
    for frame in appKitLoadBacktrace { print("SERVICE AppKit load: \(frame)") }
    precondition(!appKitLoaded, "AppKit was loaded into ImageDecodeService")
}

func idleLifetimeCheck(visibleConsumer: inout ImageDecodeConsumer?) {
    var images: [CGImage]? = surfaceImages(count: 12)
    let before = images!.map(checksum)
    let renderedBefore = images!.map { checksum(render($0, width: $0.width, height: $0.height)) }
    let heldBytes = images!.reduce(0) { $0 + $1.bytesPerRow * $1.height }
    guard let pid = servicePid() else { preconditionFailure("service pid unavailable") }
    memoryLine("before-idle-held-surfaces")
    vmmapIOSurface("before-idle-held-surfaces")
    let startedVisible = now()
    Thread.sleep(forTimeInterval: 35)
    precondition(servicePid() == pid, "service exited with visible consumers")
    print(String(format: "VISIBLE held=%.1fs serviceAlive=yes pid=%d", (now() - startedVisible) / 1000, pid))
    visibleConsumer?.invalidate()
    visibleConsumer = nil
    let startedIdle = now()
    while servicePid() == pid && now() - startedIdle < 40_000 { usleep(100_000) }
    let idleSeconds = (now() - startedIdle) / 1000
    precondition(servicePid() != pid, "service did not idle-exit within 40 seconds")
    precondition(idleSeconds >= 28 && idleSeconds <= 35, "idle interval was not approximately 30 seconds")
    precondition(images!.map(checksum) == before, "IOSurface pixels changed after creator exit")
    let renderedAfter = images!.map { checksum(render($0, width: $0.width, height: $0.height)) }
    precondition(renderedBefore == renderedAfter, "CGImage did not draw after creator exit")
    print(String(format: "IDLE exitAfter=%.3fs retainedSurfacePixels=PASS retainedImageDraw=PASS surfaces=%d bytes=%d oldPid=%d", idleSeconds, images!.count, heldBytes, pid))
    memoryLine("after-idle-exit-held-surfaces")
    vmmapIOSurface("after-idle-exit-held-surfaces")
    images = nil
    Thread.sleep(forTimeInterval: 3)
    memoryLine("after-idle-surface-release-3s")
    vmmapIOSurface("after-idle-surface-release-3s")
    let done = DispatchSemaphore(value: 0)
    let startedRestart = now()
    client.decode(unique(av64[0]), options: displayOptions(ImageDecodeOptions(maxPixelSize: 64))) { result in
        precondition(result?.image != nil)
        done.signal()
    }
    precondition(done.wait(timeout: .now() + 20) == .success)
    print(String(format: "IDLE restartDecode=%.3fms newPid=%d", now() - startedRestart, servicePid() ?? 0))
}

func driver() {
    let local = mode == "local"
    let sampler = Sampler()
    if args.contains("--cold") && !local && !anonymous {
        let deadline = now() + 5000
        while let pid = servicePid(), now() < deadline {
            _ = kill(pid, SIGKILL)
            usleep(10_000)
        }
        precondition(servicePid() == nil, "old service did not exit before cold start")
    }
    if args.contains("--prewarm") {
        let started = now()
        client.prewarm()
        usleep(300_000)
        print(String(format: "PREWARM launchLead=%.2fms", now() - started))
    }
    if args.contains("--cold") {
        let it = item(av160, 0, side: 160, name: "av160")
        let t0 = now()
        runOnMainAndWait { done in decode(it, local: local) { img in precondition(img != nil); DispatchQueue.main.async { show(img, 0); done() } } }
        print(String(format: "COLD mode=%@ firstDecode=%.2fms sinceLaunch=%.2fms", mode, now() - t0, (now() * 1_000_000 - Double(launchTime)) / 1_000_000))
        clientLog.report()
        exit(0)
    }
    var visibleConsumer: ImageDecodeConsumer? = local ? nil : client.acquireVisibleConsumer()
    if !local { client.prewarm(); usleep(300_000) }
    if !local && !anonymous { serviceFrameworkCheck("start") }
    print("LAB mode=\(local ? "local" : (anonymous ? "anonymous" : "signed-sandboxed-IOSurface")) samples=\(samples) processors=\(ProcessInfo.processInfo.activeProcessorCount) workers=\(ImageDecodeService.decodeWorkerCount)")
    memoryLine("start")
    sampler.start()

    print("== warm latency (sequential, issue->completion)")
    let classes: [(String, [Data], Int, Kind, Int)] = [("av64", av64, 64, .jpeg, 100), ("av160", av160, 160, .jpeg, 100), ("th320", th320, 320, .jpeg, 100), ("ph1280", ph1280, 1280, .jpeg, 40), ("ph2560", ph2560, 2560, .jpeg, 30), ("ph2560to640", ph2560, 640, .jpeg, 40), ("st512", st512, 512, .webp, 60), ("svgPattern", [pattern], 4096, .svg, 15)]
    for (name, pool, side, kind, n) in args.contains("--screen-only") ? [] : classes {
        clientLog.setPhase("latency-" + name)
        for i in 0 ..< 3 { let s = DispatchSemaphore(value: 0); decode(item(pool, i, side: side, kind: kind, name: name), local: local) { _ in s.signal() }; s.wait() }
        var v: [Double] = []
        for i in 0 ..< n {
            let it = item(pool, i, side: side, kind: kind, name: name)
            let s = DispatchSemaphore(value: 0)
            var ok = false
            let t0 = now()
            decode(it, local: local) { img in ok = img != nil; s.signal() }
            s.wait()
            v.append(now() - t0)
            if !ok { print("FAIL \(name)"); exit(2) }
        }
        print("LAT \(name) \(stats(v))")
        if !local && !anonymous { serviceFrameworkCheck(name) }
    }
    print("PHASE latency \(sampler.report()) \(apiReport())"); memoryLine("after-latency")
    if !local && !anonymous { serviceFrameworkCheck("after-latency") }

    print("== screenful 30x320 + 30x64, main-thread issue, main-thread delivery")
    var readyAt: [Double] = []
    var firstReadyAt: [Double] = []
    var publicationQueueDelays: [Double] = []
    var publicationTails: [Double] = []
    publicationQueueDelays.reserveCapacity(samples * 60)
    publicationTails.reserveCapacity(samples)
    let headThumbnailSizes: [CGSize] = th320.map { data in
        let source = CGImageSourceCreateWithData(data as CFData, nil)!
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)! as NSDictionary
        let width = properties[kCGImagePropertyPixelWidth] as! Int
        let height = properties[kCGImagePropertyPixelHeight] as! Int
        precondition(CGImageSourceGetType(source) as String? == "public.jpeg")
        precondition((properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
        precondition(max(width, height) == 320)
        return CGSize(width: width, height: height)
    }
    for data in av64 {
        let source = CGImageSourceCreateWithData(data as CFData, nil)!
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)! as NSDictionary
        precondition(CGImageSourceGetType(source) as String? == "public.jpeg")
        precondition((properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
        precondition(properties[kCGImagePropertyPixelWidth] as? Int == 64 && properties[kCGImagePropertyPixelHeight] as? Int == 64)
    }
    var headMedian = 0.0
    var headP95 = 0.0
    var headReadyMedian = 0.0
    var headMainMaximum = 0.0
    var budgetFailures = 0
    var mainResultCallbacks = 0
    var workerResultCallbacks = 0
    let callbackLock = NSLock()
    func screen(_ variant: String, inspectOutput: Bool = false) -> Double {
        let items = (0 ..< 60).map { i in i < 30 ? item(th320, i, side: 320, name: "th") : item(av64, i, side: 64, name: "av") }
        var elapsed = 0.0
        var productionSubscriptions: [Disposable] = []
        runOnMainAndWait { done in
            let t0 = now()
            var remaining = items.count
            let readyLock = NSLock()
            var firstReady: Double?
            var lastReady = 0.0
            let deliver: (Int, CGImage?) -> Void = { i, decodedImage in
                callbackLock.lock()
                if Thread.isMainThread { mainResultCallbacks += 1 } else { workerResultCallbacks += 1 }
                callbackLock.unlock()
                var image: CGImage?
                if args.contains("--prepare-display"), variant.hasPrefix("service-"), let decodedImage {
                    precondition(!Thread.isMainThread, "display preparation must run off main")
                    image = redraw(decodedImage, maximum: items[i].side)
                } else {
                    image = decodedImage
                }
                if variant != "local-head", variant != "service-stream", variant != "service-default", i >= 30, let decoded = image {
                    precondition(!Thread.isMainThread, "avatar composition must run off main")
                    image = displayAvatar(decoded, side: items[i].side)
                }
                if inspectOutput, let image {
                    precondition(!Thread.isMainThread, "output validation must run off main")
                    if variant == "local-head" {
                        LocalHeadReference.validateOutput(image, avatar: i >= 30, report: i == 0 || i == 30)
                    } else if variant == "service-stream" || variant == "service-default" {
                        CurrentProductionAdapter.validateOutput(image)
                    } else {
                        validateDisplayImage(image, variant: variant, opaque: variant.hasPrefix("service-") && i < 30 && !args.contains("--prepare-display"), report: i == 0)
                    }
                    if i >= 30 { validateAvatar(image) }
                }
                let readyTime = now() - t0
                readyLock.lock()
                if firstReady == nil { firstReady = readyTime }
                lastReady = max(lastReady, readyTime)
                readyLock.unlock()
                let publish = {
                    let queueDelay = now() - t0 - readyTime
                    precondition(image != nil, "nil result: \(variant) index=\(i)")
                    precondition(image!.width <= items[i].side && image!.height <= items[i].side)
                    show(image, i)
                    remaining -= 1
                    publicationQueueDelays.append(queueDelay)
                    if remaining == 0 {
                        elapsed = now() - t0
                        readyLock.lock()
                        readyAt.append(lastReady)
                        firstReadyAt.append(firstReady!)
                        publicationTails.append(elapsed - lastReady)
                        readyLock.unlock()
                        done()
                    }
                }
                if variant == "service-stream" || variant == "service-default" || variant == "local-coalesced" {
                    ImageDecodeMainDelivery.shared.enqueue(publish)
                } else if variant == "local-head" {
                    Queue.mainQueue().async(publish)
                } else {
                    DispatchQueue.main.async(execute: publish)
                }
            }
            switch variant {
            case "local-head":
                for (i, it) in items.enumerated() {
                    timedAPI {
                        if i < 30 {
                            let size = headThumbnailSizes[i % headThumbnailSizes.count]
                            LocalHeadReference.decodeThumbnail {
                                deliver(i, LocalHeadReference.thumbnail(data: it.data, width: Int(size.width), height: Int(size.height)))
                            }
                        } else {
                            LocalHeadReference.decodeAvatar {
                                deliver(i, LocalHeadReference.avatar(data: it.data, side: it.side))
                            }
                        }
                    }
                }
            case "service-stream", "service-default":
                for (i, it) in items.enumerated() {
                    timedAPI {
                        let subscription: Disposable
                        if i < 30 {
                            let size = headThumbnailSizes[i % headThumbnailSizes.count]
                            subscription = CurrentProductionAdapter.thumbnail(data: it.data, width: Int(size.width), height: Int(size.height)) { deliver(i, $0) }
                        } else {
                            subscription = CurrentProductionAdapter.avatar(data: it.data, side: it.side) { deliver(i, $0) }
                        }
                        productionSubscriptions.append(subscription)
                    }
                }
            case "service-aggregate":
                timedAPI { client.decodeBatch(items.map { ($0.data, options($0)) }) { results in
                    for (i, result) in results.enumerated() { deliver(i, result?.image) }
                } }
            case "service-perimage":
                for (i, it) in items.enumerated() { timedAPI { client.decode(it.data, options: options(it)) { deliver(i, $0?.image) } } }
            case "local-app", "local-coalesced":
                for (i, it) in items.enumerated() { timedAPI { (i < 30 ? thumbWorkers : avatarWorkers).addOperation { deliver(i, localDecode(it)) } } }
            default:
                for (i, it) in items.enumerated() { timedAPI { localWorkers.addOperation { deliver(i, localDecode(it)) } } }
            }
        }
        productionSubscriptions.forEach { $0.dispose() }
        return elapsed
    }
    let variants = local ? ["local-head", "local-app", "local-coalesced", "local-4w"] : ["local-head", "local-app", "local-coalesced", "service-stream", "service-default", "service-aggregate", "service-perimage", "local-4w"]
    for variant in variants {
        clientLog.setPhase("screen-" + variant)
        _ = screen(variant, inspectOutput: true)
        _ = transportDiagnostics.snapshot(reset: true)
        mainResultCallbacks = 0
        workerResultCallbacks = 0
        readyAt.removeAll()
        firstReadyAt.removeAll()
        publicationQueueDelays.removeAll(keepingCapacity: true)
        publicationTails.removeAll(keepingCapacity: true)
        sampler.reset()
        runOnMainAndWait { done in mainActivity.reset(); done() }
        var values: [Double] = []
        for _ in 0 ..< samples { values.append(screen(variant)); usleep(20_000) }
        var mainMaximum = 0.0
        var publicationTurns = 0
        var publicationCount = 0
        var maximumPublicationsPerTurn = 0
        var mainProfile = ""
        runOnMainAndWait { done in
            mainMaximum = max(mainActivity.maximum, mainActivity.exitObserverMaximum)
            publicationTurns = mainActivity.publicationTurns
            publicationCount = mainActivity.publicationCount
            maximumPublicationsPerTurn = mainActivity.maximumPublicationsPerTurn
            let slowestLayerSet = mainActivity.exitObserverMaximum > mainActivity.maximum ? 0 : mainActivity.slowestTurnPublicationTime
            let slowestOther = mainActivity.exitObserverMaximum > mainActivity.maximum ? mainActivity.exitObserverMaximum : mainActivity.slowestTurnOtherTime
            mainProfile = String(format: "layerSetMax=%.3fms layerSetTotal=%.3fms slowestTurnLayerSet=%.3fms slowestTurnOther=%.3fms wakeIntervalMax=%.3fms observerTailMax=%.3fms exitObserverMax=%.3fms exitObserverTotal=%.3fms exitObservers=%d", mainActivity.publicationTimeMaximum, mainActivity.publicationTimeTotal, slowestLayerSet, slowestOther, mainActivity.maximum, mainActivity.observerTailMaximum, mainActivity.exitObserverMaximum, mainActivity.exitObserverTotal, mainActivity.exitObserverCount)
            done()
        }
        print("SCREEN \(variant) \(stats(values)) decodeReady \(stats(readyAt)) firstReady \(stats(firstReadyAt))")
        print(String(format: "PHASE screen-%@ mainBlockMax=%.3fms %@ %@", variant, mainMaximum, sampler.report(), apiReport()))
        print("PUBLICATION \(variant) mainTurns=\(publicationTurns) callbacks=\(publicationCount) maxCallbacksPerTurn=\(maximumPublicationsPerTurn)")
        print("DELIVERY \(variant) queueDelay \(stats(publicationQueueDelays)) screenTail \(stats(publicationTails))")
        print("MAINPATH \(variant) \(mainProfile) resultCallbacksMain=\(mainResultCallbacks) resultCallbacksWorker=\(workerResultCallbacks) prepareDisplay=\(args.contains("--prepare-display") ? "yes" : "no")")
        let transport = transportDiagnostics.snapshot(reset: true)
        print(String(format: "TRANSPORT %@ replies=%d repliesOnMain=%d surfaceReplies=%d pixelReplies=%d replyQueueMax=%.3fms validationMax=%.3fms", variant, transport.replies, transport.repliesOnMain, transport.surfaceReplies, transport.pixelReplies, transport.maxReplyQueueDelay * 1000, transport.maxValidationDuration * 1000))
        if variant == "local-head" {
            headReadyMedian = readyAt.sorted()[readyAt.count / 2]
            headP95 = values.sorted()[min(values.count - 1, Int(Double(values.count) * 0.95))]
            headMedian = values.sorted()[values.count / 2]
            headMainMaximum = mainMaximum
        } else if variant == "service-stream" || variant == "service-default" {
            let ratio = values.sorted()[values.count / 2] / headMedian
            let readyRatio = readyAt.sorted()[readyAt.count / 2] / headReadyMedian
            let p95Ratio = values.sorted()[min(values.count - 1, Int(Double(values.count) * 0.95))] / headP95
            let mainLimit = max(headMainMaximum, 0.5)
            let completeTransport = transport.replies == samples * 60 && transport.repliesOnMain == 0 && (anonymous || transport.surfaceReplies == samples * 60)
            let pass = ratio <= 1.1 && p95Ratio <= 1.1 && mainMaximum <= mainLimit && completeTransport
            if !pass { budgetFailures += 1 }
            print(String(format: "BUDGET %@ baseline=local-head p50ToHead=%.3fx p95ToHead=%.3fx decodeReadyToHead=%.3fx mainBlock=%.3fms headMainBlock=%.3fms mainBlockLimit=%.3fms verdict=%@", variant, ratio, p95Ratio, readyRatio, mainMaximum, headMainMaximum, mainLimit, pass ? "PASS" : "FAIL"))
        }
    }
    if let profileDirectory = arg("--profile-main") {
        let directory = URL(fileURLWithPath: profileDirectory, isDirectory: true)
        try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for variant in local ? ["local-head", "local-app"] : ["local-head", "local-app", "service-stream"] {
            clientLog.setPhase("profile-" + variant)
            let path = directory.appendingPathComponent("\(anonymous ? "anonymous" : mode)-\(variant).sample.txt")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
            process.arguments = ["\(getpid())", "3", "1", "-file", path.path]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
                while process.isRunning { _ = screen(variant) }
                let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                process.waitUntilExit()
                print("PROFILE main variant=\(variant) status=\(process.terminationStatus) output=\(path.path)")
                if process.terminationStatus != 0 { print("PROFILE sample failure: \(output)") }
            } catch {
                print("PROFILE sample failure: \(error)")
            }
        }
    }
    memoryLine("after-screen")
    if args.contains("--screen-only") {
        visibleConsumer?.invalidate()
        sampler.running = false
        clientLog.report()
        exit(args.contains("--assert-budgets") && budgetFailures > 0 ? 3 : 0)
    }

    clientLog.setPhase("throughput")
    print("== throughput 500 mixed")
    var mixed: [Item] = []
    for i in 0 ..< 500 {
        switch i % 20 {
        case 0 ..< 6: mixed.append(item(av64, i, side: 64, name: "av64"))
        case 6 ..< 10: mixed.append(item(av160, i, side: 160, name: "av160"))
        case 10 ..< 16: mixed.append(item(th320, i, side: 320, name: "th320"))
        case 16, 17: mixed.append(item(st512, i, side: 512, kind: .webp, name: "st512"))
        case 18: mixed.append(item(ph1280, i, side: 640, name: "ph1280to640"))
        default: mixed.append(item(ph2560, i, side: 1280, name: "ph2560to1280"))
        }
    }
    sampler.reset()
    var retained: [CGImage] = []
    var tput = 0.0
    var failures = 0
    runOnMainAndWait { done in
        let t0 = now()
        var next = 0, inflight = 0, finished = 0
        let window = 96
        func pump() {
            while inflight < window && next < mixed.count {
                let i = next; next += 1; inflight += 1
                decode(mixed[i], local: local) { img in
                    DispatchQueue.main.async {
                        inflight -= 1; finished += 1
                        if let img = img { retained.append(img); show(img, i) } else { failures += 1 }
                        if finished == mixed.count { tput = now() - t0; done() } else { pump() }
                    }
                }
            }
        }
        pump()
    }
    print(String(format: "TPUT n=500 wall=%.1fms rate=%.1f/s failures=%d", tput, 500_000 / tput, failures))
    precondition(failures == 0, "throughput requests failed")
    print("PHASE throughput \(sampler.report()) \(apiReport())")
    memoryLine("after-throughput-retained")
    vmmapIOSurface("retained")
    runOnMainAndWait { done in retained.removeAll(); for l in layers { l.contents = nil }; done() }
    sleep(3)
    memoryLine("after-release-3s")
    vmmapIOSurface("released")

    if !local && !anonymous {
        clientLog.setPhase("crash")
        print("== crash: deliberate kill -9 mid-batch; in-flight connection errors are expected until recovery")
        sampler.reset()
        let items = (0 ..< 120).map { i in i % 6 == 5 ? item(ph1280, i, side: 640, name: "ph") : item(th320, i, side: 320, name: "th") }
        var killAt = 0.0, end = 0.0, nils = 0, okAfter = 0, probeOK = 0.0, firstAfter = 0.0
        let finishedSem = DispatchSemaphore(value: 0)
        let recoveryProbeDone = DispatchSemaphore(value: 0)
        var recoveryProbeMilliseconds = 0.0
        DispatchQueue.main.async {
            var finished = 0
            for (i, it) in items.enumerated() {
                timedAPI { client.decode(it.data, options: options(it)) { r in
                    DispatchQueue.main.async {
                        finished += 1
                        if r?.image == nil { nils += 1 } else if killAt > 0 { okAfter += 1; if firstAfter == 0 { firstAfter = now() - killAt } }
                        show(r?.image, i)
                        if finished == 10, let pid = servicePid() {
                            killAt = now()
                            clientLog.beginCrash(pid)
                            print("CRASH killing pid=\(pid) expectedConnectionErrors=yes reason=deliberate-SIGKILL")
                            precondition(kill(pid, SIGKILL) == 0)
                            client.decode(unique(av64[0]), options: displayOptions(ImageDecodeOptions(maxPixelSize: 64))) { result in
                                precondition(result?.image != nil, "post-crash probe failed")
                                recoveryProbeMilliseconds = now() - killAt
                                recoveryProbeDone.signal()
                            }
                            print("killed svc pid \(pid)")
                        }
                        if finished == items.count { end = now(); finishedSem.signal() }
                    }
                } }
            }
        }
        let got = finishedSem.wait(timeout: .now() + 30) == .success
        let probe = item(av160, 3, side: 160, name: "probe")
        let t0 = now()
        let s = DispatchSemaphore(value: 0)
        client.decode(probe.data, options: options(probe)) { r in if r?.image != nil { probeOK = now() - t0 }; s.signal() }
        _ = s.wait(timeout: .now() + 20)
        print(String(format: "CRASH allCompleted=%@ killToAllDone=%.1fms nilResults=%d successAfterKill=%d nextDecode=%.1fms newPid=%d", got ? "yes" : "NO", end - killAt, nils, okAfter, probeOK, servicePid() ?? 0))
        precondition(got && killAt > 0 && nils == 0 && probeOK > 0, "crash recovery failed")
        precondition(recoveryProbeDone.wait(timeout: .now() + 20) == .success)
        print(String(format: "CRASH killToProbe=%.3fms", recoveryProbeMilliseconds))
        print(String(format: "CRASH firstCompletionAfterKill=%.3fms", firstAfter))
        clientLog.endCrash()
        print("CRASH recovered expectedConnectionErrors=no")
        print("PHASE crash \(sampler.report()) \(apiReport())")
        memoryLine("after-crash")
    }
    if !local {
        clientLog.setPhase("mixed-size")
        mixedSizeCheck()
        if !anonymous && !args.contains("--skip-idle") {
            clientLog.setPhase("idle")
            idleLifetimeCheck(visibleConsumer: &visibleConsumer)
        } else {
            print("IDLE skipped=\(anonymous ? "anonymous transport" : "requested")")
        }
    }
    if !local && !anonymous { serviceFrameworkCheck("completed") }
    visibleConsumer?.invalidate()
    sampler.running = false
    clientLog.report()
    exit(args.contains("--assert-budgets") && budgetFailures > 0 ? 3 : 0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 1000, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
window.contentView!.wantsLayer = true
for i in 0 ..< 60 {
    let l = CALayer()
    l.frame = CGRect(x: (i % 10) * 100, y: (i / 10) * 100, width: 96, height: 96)
    l.contentsGravity = .resizeAspect
    l.actions = ["contents": NSNull()]
    window.contentView!.layer!.addSublayer(l)
    layers.append(l)
}
window.orderFrontRegardless()
let headScreen = window.screen ?? NSScreen.main
LocalHeadReference.configure(screenColorSpace: headScreen?.colorSpace?.cgColorSpace, backingScale: headScreen?.backingScaleFactor ?? 1)
CurrentProductionAdapter.configure(client: productionClient, screenColorSpace: headScreen?.colorSpace?.cgColorSpace, backingScale: headScreen?.backingScaleFactor ?? 1)
print("PRODUCTION sourceSHA256=\(CurrentProductionAdapter.sourceSHA256) requestDisplayProfile=none thumbnailWorkers=2 avatarWorkers=5 hostDraw=yes displayConversion=vImage readyAfter=render")
print("LOCALHEAD revision=\(LocalHeadReference.revision) source=git-HEAD thumbnail=chatMessagePhoto avatar=roundImage caCommit=implicit")
print("SCREENWORKLOAD thumbnails=complete-upright-no-corners avatars=circular avatarComposition=worker-before-ready caCommit=implicit")
let windowColorSpace = window.colorSpace?.cgColorSpace ?? window.screen?.colorSpace?.cgColorSpace ?? NSScreen.main?.colorSpace?.cgColorSpace ?? colorSpace
let displayColorSpace = ImageDecodeColorSpace(windowColorSpace)!
let displayColorSpaceName = displayColorSpace.colorSpace.name as String? ?? "unnamed"
print("DISPLAY colorSpace=\(displayColorSpaceName) profileBytes=\(displayColorSpace.colorSpace.copyICCData().map { CFDataGetLength($0) } ?? 0) variants=local-app,local-coalesced,local-4w,service-aggregate,service-perimage rowAlignment=64")
mainActivity.start()
DispatchQueue.main.async { Thread.detachNewThread { driver() } }
app.run()
