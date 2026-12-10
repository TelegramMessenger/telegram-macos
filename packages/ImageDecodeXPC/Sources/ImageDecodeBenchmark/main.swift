import Foundation
import AppKit
import ImageIO
import Darwin
import libwebp
import ImageDecodeXPC
import ImageDecodeServer

guard CommandLine.arguments.contains("--anonymous") || CommandLine.arguments.contains("--local") else {
    print("Use tools/tests/image-service-lab/run.sh for signed IOSurface measurements, or pass --anonymous / --local for this synthetic bench.")
    exit(2)
}

func fixture(side: Int, webP: Bool, seed: Int = 0) -> Data {
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo)!
    let pixels = context.data!.assumingMemoryBound(to: UInt32.self)
    for y in 0 ..< side {
        for x in 0 ..< side {
            let blue = UInt32((x * 131 + y * 13 + seed * 17) % 256)
            let green = UInt32((y * 79 + x / 3 + seed * 29) % 256)
            let red = UInt32((x * 47 + y / 7 + seed * 41) % 256)
            pixels[y * side + x] = 0xff000000 | red << 16 | green << 8 | blue
        }
    }
    let image = context.makeImage()!
    if webP { return convertToWebP(image, 85)! }
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    precondition(CGImageDestinationFinalize(destination))
    return data as Data
}

func elapsed(_ body: () -> Void) -> Double {
    let start = DispatchTime.now().uptimeNanoseconds
    body()
    return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
}

func referenceImage(_ data: Data, side: Int, webP: Bool) -> CGImage? {
    let image: CGImage?
    if webP {
        image = convertFromWebP(data)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    } else if let source = CGImageSourceCreateWithData(data as CFData, nil) {
        image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side, kCGImageSourceShouldCache: false] as CFDictionary)
    } else { image = nil }
    guard let image = image, let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo) else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return context.makeImage()
}

func referenceDecode(_ data: Data, side: Int, webP: Bool) -> Bool {
    return referenceImage(data, side: side, webP: webP) != nil
}

func median(_ values: [Double]) -> Double { return values.sorted()[values.count / 2] }

func screenBenchmark(client: ImageDecodeClient, count: Int, localOnly: Bool) {
    let values: [(Data, ImageDecodeOptions)] = (0 ..< 60).map { index in
        let side = index < 30 ? 320 : 64
        return (fixture(side: side, webP: false, seed: index + 1), ImageDecodeOptions(maxPixelSize: side))
    }
    precondition(Set(values.map { $0.0 }).count == 60)
    let workers = OperationQueue()
    workers.maxConcurrentOperationCount = ImageDecodeService.decodeWorkerCount
    workers.qualityOfService = .userInitiated
    let thumbnailWorkers = OperationQueue()
    thumbnailWorkers.maxConcurrentOperationCount = 2
    thumbnailWorkers.qualityOfService = .userInitiated
    let avatarWorkers = OperationQueue()
    avatarWorkers.maxConcurrentOperationCount = 5
    avatarWorkers.qualityOfService = .userInitiated
    func native(parallel: Bool, engine: Bool = false, appScheduling: Bool = false) -> Bool {
        let lock = NSLock()
        var images: [CGImage] = []
        for (data, options) in values {
            let work = {
                autoreleasepool {
                    let image: CGImage?
                    if engine, let result = ImageDecodeEngine.decode(data, options: options) {
                        image = ImageDecodeResult(surface: result.0, pixels: result.1, metadata: result.2, maximumPixelSize: options.maxPixelSize)?.image
                    } else if engine {
                        image = nil
                    } else {
                        image = referenceImage(data, side: options.maxPixelSize, webP: false)
                    }
                    lock.lock()
                    if let image = image { images.append(image) }
                    lock.unlock()
                }
            }
            if appScheduling {
                (options.maxPixelSize == 320 ? thumbnailWorkers : avatarWorkers).addOperation(work)
            } else if parallel {
                workers.addOperation(work)
            } else {
                work()
            }
        }
        workers.waitUntilAllOperationsAreFinished()
        thumbnailWorkers.waitUntilAllOperationsAreFinished()
        avatarWorkers.waitUntilAllOperationsAreFinished()
        return images.count == values.count
    }
    func remote() -> Bool {
        let done = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var images: [CGImage] = []
        var valid = true
        client.decodeBatch(values, onResult: { index, result in
            lock.lock()
            defer { lock.unlock() }
            guard let image = result?.image, image.width == values[index].1.maxPixelSize, image.height == values[index].1.maxPixelSize else {
                valid = false
                return
            }
            images.append(image)
        }, completion: { done.signal() })
        return done.wait(timeout: .now() + 20) == .success && valid && images.count == values.count
    }
    var serial: [Double] = [], parallel: [Double] = [], batch: [Double] = [], engine: [Double] = [], app: [Double] = []
    for iteration in 0 ... count {
        var timings = [Double](repeating: 0, count: 3)
        let order = iteration % 2 == 0 ? [0, 1, 2] : [2, 1, 0]
        for mode in order where mode != 2 || !localOnly {
            var success = false
            timings[mode] = elapsed { autoreleasepool { success = mode == 2 ? remote() : native(parallel: mode == 1) } }
            guard success else { print("screen60: decode failed mode=\(mode)"); exit(5) }
        }
        if iteration == 0 {
            print(String(format: "screen60 firstScreen nativeSerial=%.3fms nativeParallel=%.3fms serviceBatch=%.3fms workers=%d", timings[0], timings[1], timings[2], ImageDecodeService.decodeWorkerCount))
        } else {
            serial.append(timings[0]); parallel.append(timings[1]); batch.append(timings[2])
        }
        var engineSuccess = false
        let engineTime = elapsed { autoreleasepool { engineSuccess = native(parallel: true, engine: true) } }
        precondition(engineSuccess)
        if iteration > 0 { engine.append(engineTime) }
        var appSuccess = false
        let appTime = elapsed { autoreleasepool { appSuccess = native(parallel: true, appScheduling: true) } }
        precondition(appSuccess)
        if iteration > 0 { app.append(appTime) }
    }
    print("screen60 fixtures=30x320+30x64 distinct=60 pixelsRetainedUntilScreenComplete=true")
    print("  nativeSerial \(statistics(serial))")
    print("  nativeParallel \(statistics(parallel))")
    print("  engineParallel \(statistics(engine))")
    print("  nativeAppQueues thumbnails=2 avatars=5 \(statistics(app))")
    if !localOnly {
        print("  serviceBatch \(statistics(batch))")
        print(String(format: "  batchRatio appQueues=%.3fx serial=%.3fx parallel=%.3fx", median(batch) / median(app), median(batch) / median(serial), median(batch) / median(parallel)))
    }
}

func statistics(_ values: [Double]) -> String {
    let sorted = values.sorted()
    let mean = values.reduce(0, +) / Double(values.count)
    return String(format: "p50=%.3fms p95=%.3fms mean=%.3fms throughput=%.1f/s", sorted[sorted.count / 2], sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))], mean, 1000 / mean)
}

func peakResidentKB() -> Int {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Int(usage.ru_maxrss) / 1024
}

func residentKB() -> Int {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? Int(info.resident_size) / 1024 : -1
}

func servicePeakResidentKB(_ connection: NSXPCConnection?) -> String {
    guard let proxy = connection?.remoteObjectProxy as? ImageDecodeServiceXPC else { return "unavailable" }
    let signal = DispatchSemaphore(value: 0)
    var bytes: UInt64 = 0
    proxy.memory { bytes = $0; signal.signal() }
    guard signal.wait(timeout: .now() + 1) == .success else { return "unavailable" }
    return String(bytes / 1024)
}

func footprintKB() -> (Int, Int) {
    var info = rusage_info_v4()
    let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
    guard result == 0 else { return (0, 0) }
    return (Int(info.ri_phys_footprint / 1024), Int(info.ri_lifetime_max_phys_footprint / 1024))
}

func percentile(_ values: [Double], _ p: Double) -> Double {
    let sorted = values.sorted()
    return sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * p))]
}

func webPStickerLifetime(client: ImageDecodeClient) {
    let side = 512
    let inputs = (0 ..< 12).map { seed in autoreleasepool { fixture(side: side, webP: true, seed: seed) } }
    for cycle in 0 ..< 2 {
        let baseline = footprintKB().0
        var decoders: [RemoteWebPImageDecoder] = []
        var images: [CGImage] = []
        let openTime = elapsed {
            for data in inputs {
                autoreleasepool {
                    guard let decoder = RemoteWebPImageDecoder(data: data, scale: 1, client: client), decoder.frameCount == 1,
                          let frame = decoder.frame(at: 0, decodeForDisplay: true)?.image,
                          let image = frame.cgImage(forProposedRect: nil, context: nil, hints: nil),
                          image.width == side, image.height == side else { fatalError("static WebP open failed") }
                    decoders.append(decoder)
                    images.append(image)
                }
            }
        }
        let opened = footprintKB().0
        let repeatTime = elapsed {
            for decoder in decoders {
                autoreleasepool {
                    precondition(decoder.frame(at: 0, decodeForDisplay: true)?.image != nil)
                }
            }
        }
        let checksum = images.reduce(UInt64(0)) { sum, image in
            autoreleasepool {
                guard let bytes = image.dataProvider?.data as Data? else { fatalError("missing sticker pixels") }
                return bytes.reduce(sum) { ($0 ^ UInt64($1)) &* 1099511628211 }
            }
        }
        images.removeAll()
        decoders.removeAll()
        let closed = footprintKB().0
        Thread.sleep(forTimeInterval: 0.5)
        let idle = footprintKB().0
        print(String(format: "stickers cycle=%d baselineKiB=%d openKiB=%d closeKiB=%d idleKiB=%d openMs=%.3f repeatMs=%.3f pixels=%llu", cycle, baseline, opened, closed, idle, openTime, repeatTime, checksum))
    }
}

func workingSetBenchmark(client: ImageDecodeClient) {
    var items: [(Data, ImageDecodeOptions)] = []
    for seed in 0 ..< 80 { items.append((autoreleasepool { fixture(side: 512, webP: true, seed: seed) }, ImageDecodeOptions(maxPixelSize: 200, format: .webP))) }
    for seed in 0 ..< 60 { items.append((autoreleasepool { fixture(side: 1280, webP: false, seed: 100 + seed) }, ImageDecodeOptions(maxPixelSize: 320, format: .automatic))) }
    for seed in 0 ..< 4 { items.append((autoreleasepool { fixture(side: 2560, webP: false, seed: 200 + seed) }, ImageDecodeOptions(maxPixelSize: 640, format: .automatic))) }
    if CommandLine.arguments.contains("--identity") {
        for index in items.indices { items[index].1.sourceIdentity = "bench:\(index)" }
    }
    let visible = 24
    var order: [Int] = []
    for pass in 0 ..< 3 {
        let forward = Array(stride(from: 0, through: items.count - visible, by: 6))
        for top in (pass % 2 == 0 ? forward : forward.reversed()) { order.append(contentsOf: top ..< top + visible) }
    }
    var latencies: [Double] = []
    var hits = 0
    let threshold = 0.15
    let start = footprintKB()
    let total = elapsed {
        for index in order {
            let (data, options) = items[index]
            var ok = false
            let ms = elapsed { autoreleasepool { ok = client.decodeSynchronously(data, options: options)?.image != nil } }
            guard ok else { print("working-set: decode failed at \(index)"); exit(4) }
            latencies.append(ms)
            if ms < threshold { hits += 1 }
        }
    }
    let end = footprintKB()
    print(String(format: "working-set identity=\(CommandLine.arguments.contains("--identity")) cacheMB=%d requests=%d hits=%d hitRate=%.3f p50=%.3fms p95=%.3fms total=%.1fms footprintKB=%d->%d peakKB=%d", ImageDecodeClient.cacheCostLimit / 1024 / 1024, order.count, hits, Double(hits) / Double(order.count), percentile(latencies, 0.5), percentile(latencies, 0.95), total, start.0, end.0, end.1))
}

let anonymous = CommandLine.arguments.contains("--anonymous")
let localOnly = CommandLine.arguments.contains("--local")
let reference = CommandLine.arguments.contains("--reference")
let cacheResults = CommandLine.arguments.contains("--cache")
let screenOnly = CommandLine.arguments.contains("--screen-only")
let count = CommandLine.arguments.contains("--quick") ? 8 : 80
if let index = CommandLine.arguments.firstIndex(of: "--cache-mb"), index + 1 < CommandLine.arguments.count, let megabytes = Int(CommandLine.arguments[index + 1]) {
    ImageDecodeClient.cacheCostLimit = megabytes * 1024 * 1024
}
let workingSet = CommandLine.arguments.contains("--working-set")
var listener: NSXPCListener?
var service: ImageDecodeService?
var connection: NSXPCConnection?
let client: ImageDecodeClient
if anonymous {
    let localService = ImageDecodeService()
    localService.requiresSandbox = false
    let localListener = NSXPCListener.anonymous()
    localListener.delegate = localService
    localListener.resume()
    service = localService
    listener = localListener
    let endpoint = localListener.endpoint
    client = ImageDecodeClient(cachesResults: cacheResults) {
        let value = NSXPCConnection(listenerEndpoint: endpoint)
        connection = value
        return value
    }
} else {
    client = ImageDecodeClient(cachesResults: cacheResults) {
        let value = NSXPCConnection(serviceName: "org.telegram.ImageDecodeBenchmark.Service")
        connection = value
        return value
    }
}

client.log = { print($0) }

DispatchQueue.global(qos: .userInitiated).async {
    print("mode=\(localOnly ? "local-only" : (anonymous ? "anonymous-same-process-XPC" : "sandboxed-service-XPC")) samples=\(count) hostCache=\(cacheResults ? "enabled" : "disabled") baseline=\(reference ? "original-ImageIO-WebP" : "service-engine-in-process")")
    if anonymous && CommandLine.arguments.contains("--webp-sticker-lifetime") {
        webPStickerLifetime(client: client)
        withExtendedLifetime((listener, service)) { exit(0) }
    }
    if workingSet {
        workingSetBenchmark(client: client)
        withExtendedLifetime((listener, service)) { exit(0) }
    }
    screenBenchmark(client: client, count: count, localOnly: localOnly)
    let fixtures = [("avatar64", 64, 64, false), ("avatar160", 160, 160, false), ("thumb320", 320, 320, false), ("photo1280", 1280, 1280, false), ("photo2560", 2560, 2560, false), ("photo1280to320", 1280, 320, false), ("photo2560to320", 2560, 320, false), ("photo1280to640", 1280, 640, false), ("photo2560to640", 2560, 640, false), ("sticker512", 512, 512, true)]
    for (name, sourceSide, side, webP) in screenOnly ? [] : fixtures {
        let data = autoreleasepool { fixture(side: sourceSide, webP: webP) }
        let options = ImageDecodeOptions(maxPixelSize: side, format: webP ? .webP : .automatic)
        let decodeLocally = { reference ? referenceDecode(data, side: side, webP: webP) : ImageDecodeEngine.decode(data, options: options) != nil }
        var localSuccess = false
        let localCold = elapsed { autoreleasepool { localSuccess = decodeLocally() } }
        guard localSuccess else { print("\(name): local decode failed"); exit(2) }
        var remoteSuccess = false
        let cold = localOnly ? 0 : elapsed { autoreleasepool { remoteSuccess = client.decodeSynchronously(data, options: options)?.image != nil } }
        if !localOnly && !remoteSuccess { print("\(name): service unavailable cold=\(cold)ms"); exit(3) }
        var local: [Double] = [], remote: [Double] = []
        for _ in 0 ..< count {
            local.append(elapsed { autoreleasepool { _ = decodeLocally() } })
            if !localOnly {
                remote.append(elapsed { autoreleasepool { remoteSuccess = client.decodeSynchronously(data, options: options)?.image != nil } })
                guard remoteSuccess else { print("\(name): remote decode failed"); exit(4) }
            }
        }
        print(String(format: "%@ bytes=%d localCold=%.3fms remoteCold=%.3fms", name, data.count, localCold, cold))
        print("  local \(statistics(local))")
        if !localOnly { print("  remote \(statistics(remote))") }
        print("  hostRSS=\(residentKB())KiB hostPeakRSS=\(peakResidentKB())KiB servicePeakRSS=\(servicePeakResidentKB(connection))KiB")
    }
    withExtendedLifetime((listener, service)) { exit(0) }
}
dispatchMain()
