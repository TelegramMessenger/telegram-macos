import AppKit
import CommonCrypto
import LoomCompiler
import LoomCore
import LoomStore
import LoomTelegram
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI

public final class TelegramShowcaseStubImages: LoomImageSource {
    public init() {}

    public func handles(_ name: String) -> Bool {
        name.hasPrefix("emoji:") || name.hasPrefix("sticker:") || name.hasPrefix("photo:") || name.hasPrefix("peer:") || name.hasPrefix("file:")
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let w = max(1, Int(size.width * scale))
        let h = max(1, Int(size.height * scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        var stableHash: UInt64 = 14_695_981_039_346_656_037
        for byte in name.utf8 {
            stableHash ^= UInt64(byte)
            stableHash &*= 1_099_511_628_211
        }
        let hue = CGFloat(stableHash % 360) / 360.0
        ctx.setFillColor(NSColor(hue: hue, saturation: 0.55, brightness: 0.85, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: CGFloat(w) * 0.08, dy: CGFloat(h) * 0.08))
        update(ctx.makeImage(), false)
        return LoomImageRequest(cancel: {})
    }
}

public enum TelegramShowcaseLab {
    public struct Entry: Codable, Equatable {
        public let id: String
        public let title: String
        public let mode: String
        public let theme: String
        public let width: Int
        public let height: Int
        public let elements: Int
        public let layers: Int
        public let warnings: Int
        public let sha256: String
        public let bytes: Int
        public let path: String
    }

    public struct Options {
        public var mode: TelegramReadMockBackend.Mode
        public var dark: Bool
        public var width: CGFloat
        public var height: CGFloat
        public var fit: Bool
        public var taps: [String]
        public var strings: [String: String]

        public init(
            mode: TelegramReadMockBackend.Mode = .populated,
            dark: Bool = false,
            width: CGFloat = 540,
            height: CGFloat = 900,
            fit: Bool = false,
            taps: [String] = [],
            strings: [String: String] = [:]
        ) {
            self.mode = mode
            self.dark = dark
            self.width = width
            self.height = height
            self.fit = fit
            self.taps = taps
            self.strings = strings
        }
    }

    public static func makeSeededStore(seed: [String: Value] = TelegramReadMockBackend.defaultStoreSeed) -> LoomLibraries {
        LoomStoreLibrary.make(makeSeededStoreSession(seed: seed))
    }

    public static func makeSeededStoreSession(seed: [String: Value] = TelegramReadMockBackend.defaultStoreSeed) -> LoomStoreSession {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let namespace = LoomStoreNamespace.document(id: "loom-lab-telegram", publisher: .content(hash: "demo", scope: "lab"))
        let ready = DispatchSemaphore(value: 0)
        store.prepare(namespace) { ready.signal() }
        _ = ready.wait(timeout: .now() + 2.0)
        if !seed.isEmpty {
            store.apply(namespace, seed.map { .set($0.key, $0.value) })
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        return store.session(namespace)
    }

    public static func runCLI(arguments: [String], strings: [String: String] = [:]) -> Bool {
        guard arguments.count >= 2 else {
            fputs("usage: --telegram-shot <page-id|all> <out-file-or-dir> [--dark] [--fit] [--mode populated|empty|loading|error] [--width W] [--height H] [--tap id]\n", stderr)
            return false
        }
        let target = arguments[0]
        let out = arguments[1]
        let rawOptions = Array(arguments.dropFirst(2))
        let modeName = optionValue("--mode", in: rawOptions) ?? "populated"
        guard let mode = TelegramReadMockBackend.Mode(rawValue: modeName) else {
            fputs("invalid --mode \(modeName)\n", stderr)
            return false
        }
        let options = Options(
            mode: mode,
            dark: rawOptions.contains("--dark"),
            width: CGFloat(Double(optionValue("--width", in: rawOptions) ?? "") ?? 540),
            height: CGFloat(Double(optionValue("--height", in: rawOptions) ?? "") ?? 900),
            fit: rawOptions.contains("--fit"),
            taps: allOptionValues("--tap", in: rawOptions),
            strings: strings
        )
        do {
            let entries = try capture(target: target, to: URL(fileURLWithPath: out), options: options)
            for entry in entries {
                print("\(entry.id) [\(entry.mode)/\(entry.theme)] \(entry.width)x\(entry.height) elements=\(entry.elements) layers=\(entry.layers) bytes=\(entry.bytes) sha256=\(entry.sha256.prefix(12))")
            }
            return true
        } catch {
            fputs("telegram-shot error: \(error)\n", stderr)
            return false
        }
    }

    @discardableResult
    public static func capture(target: String, to output: URL, options: Options = Options()) throws -> [Entry] {
        let pages: [TelegramReadDemoPage]
        let isBatch = target == "all"
        if isBatch {
            pages = TelegramReadLibrary.galleryPages
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        } else if let page = TelegramReadLibrary.galleryPage(target) {
            pages = [page]
            try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        } else {
            throw NSError(domain: "TelegramShowcaseLab", code: 1, userInfo: [NSLocalizedDescriptionKey: "unknown telegram demo page: \(target)"])
        }

        var entries: [Entry] = []
        try LoomView.withSoftwareSnapshot {
            for page in pages {
                let destination = isBatch ? output.appendingPathComponent("\(page.id).png") : output
                let entry = try renderPage(page, to: destination, options: options)
                entries.append(entry)
            }
        }

        if isBatch {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let report = try encoder.encode(entries)
            try report.write(to: output.appendingPathComponent("report.json"), options: .atomic)
        }
        return entries
    }

    private static func renderPage(_ page: TelegramReadDemoPage, to output: URL, options: Options) throws -> Entry {
        let backend = TelegramReadMockBackend(mode: options.mode)
        let storeSeed: [String: Value] = options.mode == .error ? [:] : TelegramReadMockBackend.defaultStoreSeed
        let storeLib = makeSeededStore(seed: storeSeed)
        let libraries = LoomTelegramLibraries.registry()
            .merged(with: storeLib)
            .merged(with: TelegramReadLibrary.make(backend: backend))

        var warnings: [CompileError] = []
        let document = try LoomCompiler.compile(
            page.source,
            prelude: LoomPrelude.telegram,
            libraries: libraries,
            trust: .app,
            warnings: { warnings.append($0) }
        )
        guard warnings.isEmpty else {
            throw NSError(domain: "TelegramShowcaseLab", code: 2, userInfo: [NSLocalizedDescriptionKey: "\(page.id) warnings: \(warnings.map(\.message).joined(separator: "; "))"])
        }

        var context = LoomUIContext(theme: options.dark ? .dark : .light, localize: { options.strings[$0] ?? $0 })
        context.libraries = libraries

        var size = NSSize(width: options.width, height: options.height)
        let view = LoomView(document: document, context: context, frame: NSRect(origin: .zero, size: size), trust: .app)
        view.images = TelegramShowcaseStubImages()
        defer { view.runtime.stopSources() }

        view.updateNow()
        pump(0.02)
        _ = view.runtime.flush()
        view.updateNow()

        for tapId in options.taps {
            guard let element = view.elements(where: { $0.style.id == tapId }).first else {
                throw NSError(domain: "TelegramShowcaseLab", code: 3, userInfo: [NSLocalizedDescriptionKey: "tap target not found in \(page.id): \(tapId)"])
            }
            _ = view.automationTap(element)
            pump(0.02)
            _ = view.runtime.flush()
            view.updateNow()
        }

        if options.fit {
            let measured = view.layoutEngine.size(view.runtime.root, CGSize(width: size.width, height: .infinity)).height
            size.height = max(size.height, ceil(measured))
            view.frame = NSRect(origin: .zero, size: size)
            view.updateNow()
        }

        guard let png = view.snapshotPNG(scale: 2) else {
            throw NSError(domain: "TelegramShowcaseLab", code: 4, userInfo: [NSLocalizedDescriptionKey: "snapshotPNG failed for \(page.id)"])
        }
        try png.write(to: output, options: .atomic)

        let elements = view.elements(where: { _ in true }, limit: 4096).count
        let layers = view.metrics.liveLayers
        let digest = sha256Hex(png)
        return Entry(
            id: page.id,
            title: page.title,
            mode: options.mode.rawValue,
            theme: options.dark ? "dark" : "light",
            width: Int(size.width * 2),
            height: Int(size.height * 2),
            elements: elements,
            layers: layers,
            warnings: warnings.count,
            sha256: digest,
            bytes: png.count,
            path: output.path
        )
    }

    private static func pump(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            _ = RunLoop.current.run(mode: .default, before: deadline)
        }
    }

    private static func optionValue(_ flag: String, in options: [String]) -> String? {
        guard let idx = options.firstIndex(of: flag), idx + 1 < options.count else { return nil }
        return options[idx + 1]
    }

    private static func sha256Hex(_ data: Data) -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { buffer in
            _ = CC_SHA256(buffer.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func allOptionValues(_ flag: String, in options: [String]) -> [String] {
        var result: [String] = []
        var i = 0
        while i + 1 < options.count {
            if options[i] == flag {
                result.append(options[i + 1])
                i += 2
            } else {
                i += 1
            }
        }
        return result
    }
}
