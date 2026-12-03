#if DEBUG
import Cocoa
import AVFoundation
import PDFKit
import Postbox
import TelegramMedia
import TelegramMediaPlayer
import TGUIKit
import SwiftSignalKit
import ApiCredentials
import ChatExportUI
import TelegramTheme
import PasscodeUI
import ColorPalette
import ThemeSettings

final class MediaEncryptionLab {
    private let output: String
    private let fixtures: String
    private var report: [String] = []
    private var failures = 0
    private var window: NSWindow?
    private var keep: [AnyObject] = []
    private var mediaBox: MediaBox?
    private var lottieCache: String = ""

    static func runIfRequested() -> Bool {
        guard let output = ProcessInfo.processInfo.environment["TG_MEDIA_LAB"], let fixtures = ProcessInfo.processInfo.environment["TG_MEDIA_LAB_FIXTURES"] else {
            return false
        }
        if ApiEnvironment.isolatedTestProfile == nil {
            try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
            try? "FAIL the lab rewrites the container's Lottie cache, run it with TG_ISOLATED_PROFILE".write(toFile: output + "/report.txt", atomically: true, encoding: .utf8)
            exit(1)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let lab = MediaEncryptionLab(output: output, fixtures: fixtures)
        DispatchQueue.main.async {
            lab.start()
        }
        app.run()
        return true
    }

    private init(output: String, fixtures: String) {
        self.output = output
        self.fixtures = fixtures
    }

    private func check(_ name: String, _ condition: Bool, _ detail: String = "") {
        if !condition {
            self.failures += 1
        }
        self.report.append("\(condition ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : " — " + detail)")
    }

    private func hasHeader(_ path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else {
            return false
        }
        defer {
            handle.closeFile()
        }
        return handle.readData(ofLength: 8) == Data("TGMBENC1".utf8)
    }

    private func start() {
        try? FileManager.default.createDirectory(atPath: self.output, withIntermediateDirectories: true)
        let base = self.output + "/media"
        try? FileManager.default.removeItem(atPath: base)
        let legacyBase = self.output + "/legacy-media"
        try? FileManager.default.removeItem(atPath: legacyBase)
        let legacy = MediaBox(basePath: legacyBase, isMainProcess: false)
        var legacyPaths: [String: String] = [:]
        for name in ["photo.jpg", "animation.mp4"] {
            if let data = FileManager.default.contents(atPath: self.fixtures + "/" + name) {
                let id = MediaResourceId("legacy-" + name.replacingOccurrences(of: ".", with: "-"))
                legacy.storeResourceData(id, data: data, synchronous: true)
                legacyPaths[name] = legacy.completedResourceStoragePath(id: id, pathExtension: name == "photo.jpg" ? "jpg" : nil)
            }
        }
        self.check("legacy files start as plaintext", legacyPaths.values.allSatisfy { !self.hasHeader($0) } && legacyPaths.count == 2)
        MediaBox.encryptsNewMediaByDefault = true
        var legacyKey = Data(count: 32)
        legacyKey.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, 32) }
        legacy.configureEncryption(key: MediaBoxEncryptionKey(id: 9, key: legacyKey)!)
        let migrated = DispatchSemaphore(value: 0)
        var migration = MediaBoxEncryptionMigrationResult()
        legacy.migrateExistingFilesToEncryption(completion: { result in
            migration = result
            migrated.signal()
        })
        let _ = migrated.wait(timeout: .now() + 30)
        self.check("migration encrypted the legacy files", migration.encrypted == 2, "\(migration)")
        self.check("migrated files carry the header", legacyPaths.values.allSatisfy { self.hasHeader($0) })
        self.check("migrated photo still decodes", legacyPaths["photo.jpg"].flatMap { MediaBoxContent.read(path: $0) }.flatMap { NSImage(data: $0) } != nil)
        self.check("migrated animation still plays", legacyPaths["animation.mp4"].flatMap { AVGifData.dataFrom($0) } != nil)
        self.keep.append(legacy)

        let mediaBox = MediaBox(basePath: base, isMainProcess: true)
        var keyBytes = Data(count: 32)
        keyBytes.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, 32) }
        mediaBox.configureEncryption(key: MediaBoxEncryptionKey(id: 7, key: keyBytes)!)
        self.mediaBox = mediaBox
        makeLottieRenderer = { data, color, fitzModifier in
            return makeAppLottieRenderer(data, color: color, fitzModifier: fitzModifier)
        }
        guard let container = ApiEnvironment.containerURL?.path else {
            self.check("isolated container exists", false)
            self.finish()
            return
        }
        let lottieCache = container + "/lottie-animations"
        try? FileManager.default.removeItem(atPath: lottieCache)
        mediaBox.protect(directory: lottieCache)
        self.lottieCache = lottieCache

        var paths: [String: String] = [:]
        var originals: [String: Data] = [:]
        for name in ["photo.jpg", "photo.png", "video.mp4", "animation.mp4", "document.pdf", "audio.m4a", "sticker.tgs"] {
            guard let data = FileManager.default.contents(atPath: self.fixtures + "/" + name) else {
                self.check("fixture \(name)", false, "missing")
                continue
            }
            let id = MediaResourceId("lab-" + name.replacingOccurrences(of: ".", with: "-"))
            mediaBox.storeResourceData(id, data: data, synchronous: true)
            guard let path = mediaBox.completedResourceStoragePath(id: id) else {
                self.check("stored \(name)", false)
                continue
            }
            paths[name] = path
            originals[name] = data
            self.check("\(name) is encrypted on disk", self.hasHeader(path))
            self.check("\(name) plaintext is not on disk", FileManager.default.contents(atPath: path)?.range(of: data.prefix(256)) == nil)
            self.check("\(name) decrypts to the original", MediaBoxContent.read(path: path) == data)
        }

        let window = NSWindow(contentRect: NSMakeRect(80, 80, 960, 560), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Media Encryption Lab"
        let content = NSView(frame: NSMakeRect(0, 0, 960, 560))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor
        window.contentView = content
        self.window = window

        if let path = paths["photo.jpg"] {
            let image = MediaBoxContent.read(path: path).flatMap { NSImage(data: $0) }
            self.check("JPEG decodes from the encrypted file", image != nil && (image?.size.width ?? 0) > 0)
            let view = NSImageView(frame: NSMakeRect(20, 300, 300, 225))
            view.imageScaling = .scaleProportionallyUpOrDown
            view.image = image
            content.addSubview(view)
            self.check("raw path read fails (proves encryption)", NSImage(contentsOfFile: path) == nil)
        }
        if let path = paths["photo.png"] {
            let image = MediaBoxContent.read(path: path).flatMap { NSImage(data: $0) }
            self.check("PNG decodes from the encrypted file", image != nil)
            let thumbnail = MediaBoxContent.read(path: path).flatMap { downsampledImage(data: $0, maxPixelSize: 200) }
            self.check("downsampled PNG from data", thumbnail != nil)
            let view = NSImageView(frame: NSMakeRect(340, 300, 170, 225))
            view.imageScaling = .scaleProportionallyUpOrDown
            view.image = thumbnail
            content.addSubview(view)
        }
        if let path = paths["animation.mp4"] {
            let gif = AVGifData.dataFrom(path)
            self.check("AVGifData opens the encrypted animation", gif != nil)
            let player = GIFPlayerView(frame: NSMakeRect(530, 300, 200, 200))
            content.addSubview(player)
            player.set(data: gif)
            self.keep.append(player)
            let source = SoftwareVideoSource(path: path, hintVP9: false, unpremultiplyAlpha: true)
            let (frame, _, _, _) = source.readImage()
            self.check("FFmpeg decodes a frame of the encrypted animation", frame != nil)
            let view = NSImageView(frame: NSMakeRect(750, 300, 190, 190))
            view.imageScaling = .scaleProportionallyUpOrDown
            view.image = frame
            content.addSubview(view)
            self.check("FFmpeg media info of the encrypted file", (extractFFMpegMediaInfo(path: path)?.video?.duration.seconds ?? 0) > 0)
        }
        if let path = paths["video.mp4"] {
            let asset = mediaBoxAsset(path: path, pathExtension: "mp4")
            self.check("video streams through the resource loader", mediaBoxAssetIsStreamed(asset))
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            let first = try? generator.copyCGImage(at: .zero, actualTime: nil)
            self.check("first frame of the encrypted video", first != nil)
            let item = AVPlayerItem(asset: asset)
            let player = AVPlayer(playerItem: item)
            player.isMuted = true
            let layerView = NSView(frame: NSMakeRect(20, 40, 400, 225))
            layerView.wantsLayer = true
            let playerLayer = AVPlayerLayer(player: player)
            playerLayer.frame = layerView.bounds
            layerView.layer?.addSublayer(playerLayer)
            content.addSubview(layerView)
            player.play()
            self.keep.append(player)
            self.keep.append(item)
        }
        if let path = paths["audio.m4a"] {
            let asset = mediaBoxAsset(path: path, pathExtension: "m4a", mimeType: "audio/mp4")
            let semaphore = DispatchSemaphore(value: 0)
            asset.loadValuesAsynchronously(forKeys: ["duration", "tracks"]) {
                semaphore.signal()
            }
            let _ = semaphore.wait(timeout: .now() + 10)
            self.check("audio duration through the resource loader", asset.duration.seconds > 2.5, "\(asset.duration.seconds)")
        }
        if let path = paths["document.pdf"] {
            let lease = MediaBoxContent.lease(path: path, fileName: "Secret.pdf")
            self.check("QuickLook lease is a decrypted copy", lease?.isDecryptedCopy == true)
            if let lease = lease {
                let document = PDFDocument(url: lease.url)
                self.check("PDF opens from the lease", document?.pageCount == 1)
                var info = stat()
                stat(lease.path, &info)
                self.check("lease file is private (0600)", info.st_mode & 0o777 == 0o600)
                let leasePath = lease.path
                lease.release()
                MediaBoxPlaintextLeaseStore.shared.purgeAll()
                self.check("lease purged", !FileManager.default.fileExists(atPath: leasePath))
                if let document = PDFDocument(data: MediaBoxContent.read(path: path) ?? Data()), let page = document.page(at: 0) {
                    let view = NSImageView(frame: NSMakeRect(440, 40, 300, 225))
                    view.imageScaling = .scaleProportionallyUpOrDown
                    view.image = page.thumbnail(of: NSMakeSize(300, 200), for: .mediaBox)
                    content.addSubview(view)
                }
            }
            let exported = self.output + "/exported.pdf"
            try? FileManager.default.removeItem(atPath: exported)
            self.check("Save As writes the plaintext", (try? MediaBoxContent.copyItem(atPath: path, toPath: exported)) != nil && FileManager.default.contents(atPath: exported) == originals["document.pdf"])
        }
        if let path = paths["sticker.tgs"], let data = MediaBoxContent.read(path: path) {
            let view = LottiePlayerView(frame: NSMakeRect(760, 60, 180, 180))
            content.addSubview(view)
            view.set(LottieAnimation(compressed: data, key: .init(key: .bundle("media-encryption-lab"), size: NSMakeSize(180, 180)), cachePurpose: .temporaryLZ4(.thumb), playPolicy: .loop))
            self.keep.append(view)
            self.check("TGS sticker data decrypts", data.count > 0)
        }

        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: self.lottieCache)) ?? []
            let dataFiles = names.filter { $0.hasSuffix("-data") }
            let mapFiles = names.filter { $0.hasSuffix("-map") }
            self.check("Lottie frame cache was written", !dataFiles.isEmpty && !mapFiles.isEmpty, "\(names.count) files")
            self.check("Lottie frame cache is encrypted", !dataFiles.isEmpty && dataFiles.allSatisfy { self.hasHeader(self.lottieCache + "/" + $0) })
            self.check("Lottie frame map is encrypted", !mapFiles.isEmpty && mapFiles.allSatisfy { self.hasHeader(self.lottieCache + "/" + $0) })
            self.capture()
            self.finish()
        }
    }

    private func capture() {
        guard let window = self.window else {
            return
        }
        typealias CaptureFunction = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW), let symbol = dlsym(handle, "CGWindowListCreateImage") else {
            return
        }
        let capture = unsafeBitCast(symbol, to: CaptureFunction.self)
        if let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue() {
            let rep = NSBitmapImageRep(cgImage: image)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: self.output + "/lab.png"))
            self.check("window captured", true)
        }
    }

    private func finish() {
        self.report.append(self.failures == 0 ? "ALL PASSED" : "\(self.failures) FAILED")
        try? self.report.joined(separator: "\n").write(toFile: self.output + "/report.txt", atomically: true, encoding: .utf8)
        exit(self.failures == 0 ? 0 : 1)
    }
}

final class ExportPasswordLab {
    private let output: String
    private var report: [String] = []
    private var failures = 0
    private var window: Window?
    private let password = "Kp7=mXq2!r"
    private let pasteboard = NSPasteboard(name: NSPasteboard.Name("org.telegram.export-lab.\(getpid())"))

    static func runIfRequested() -> Bool {
        guard let output = ProcessInfo.processInfo.environment["TG_EXPORT_LAB"] else {
            return false
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let lab = ExportPasswordLab(output: output)
        DispatchQueue.main.async {
            lab.start()
        }
        app.run()
        return true
    }

    private init(output: String) {
        self.output = output
    }

    private func check(_ name: String, _ condition: Bool, _ detail: String = "") {
        if !condition {
            self.failures += 1
        }
        self.report.append("\(condition ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : " — " + detail)")
    }

    private func after(_ delay: Double, _ f: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: f)
    }

    private func capture(_ name: String) {
        guard let window = self.window else {
            return
        }
        typealias CaptureFunction = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW), let symbol = dlsym(handle, "CGWindowListCreateImage") else {
            self.check("\(name) captured", false)
            return
        }
        let capture = unsafeBitCast(symbol, to: CaptureFunction.self)
        if let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue() {
            let rep = NSBitmapImageRep(cgImage: image)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: self.output + "/" + name + ".png"))
            self.check("\(name) captured", true)
        } else {
            self.check("\(name) captured", false)
        }
    }

    private func start() {
        try? FileManager.default.createDirectory(atPath: self.output, withIntermediateDirectories: true)
        self.pasteboard.clearContents()
        let window = Window(contentRect: NSMakeRect(120, 120, 720, 860), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Export Password Lab"
        window.isReleasedWhenClosed = false
        let content = View(frame: NSMakeRect(0, 0, 720, 860))
        content.backgroundColor = theme.colors.background
        window.contentView = content
        window.makeKeyAndOrderFront(nil)
        self.window = window
        let folder = URL(fileURLWithPath: NSTemporaryDirectory() + "Telegram Export 2026-11-14")

        let first = EncryptedExportLab(window: window, password: self.password, pasteboard: self.pasteboard)
        after(0.3) {
            first.showProgress(peerTitle: "Design Team")
        }
        after(1.8) {
            self.check("progress dialog is shown", first.isShowingModals)
            self.capture("export-progress")
            first.closeAll()
        }
        after(2.6) {
            first.showReady(folderURL: folder)
        }
        after(4.0) {
            self.check("ready dialog is shown", first.isShowingModals)
            self.capture("export-ready")
            first.pressDone()
        }
        after(5.4) {
            self.check("closing without copying keeps a dialog open", first.isShowingModals)
            self.check("nothing was copied", self.pasteboard.string(forType: .string) == nil && !first.copied)
            self.capture("export-save-alert")
            first.closeAll()
        }
        let second = EncryptedExportLab(window: window, password: self.password, pasteboard: self.pasteboard)
        after(6.4) {
            second.copyPassword()
            self.check("Copy Password puts the password on the pasteboard", self.pasteboard.string(forType: .string) == self.password && second.copied)
            self.check("the copied password is marked concealed", self.pasteboard.types?.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) == true)
            second.showReady(folderURL: folder)
        }
        after(7.9) {
            self.capture("export-ready-copied")
            second.pressDone()
        }
        after(9.0) {
            self.capture("export-after-done")
        }
        after(12.5) {
            self.check("Done closes at once after the password was copied", !second.isShowingModals)
            self.finish()
        }
    }

    private func finish() {
        self.pasteboard.releaseGlobally()
        self.report.append(self.failures == 0 ? "ALL PASSED" : "\(self.failures) FAILED")
        try? self.report.joined(separator: "\n").write(toFile: self.output + "/report.txt", atomically: true, encoding: .utf8)
        exit(self.failures == 0 ? 0 : 1)
    }
}

final class OptimizeDatabaseLab {
    private let output: String
    private var window: Window?

    static func runIfRequested() -> Bool {
        guard let output = ProcessInfo.processInfo.environment["TG_OPTIMIZE_LAB"] else {
            return false
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let lab = OptimizeDatabaseLab(output: output)
        DispatchQueue.main.async {
            lab.start()
        }
        app.run()
        return true
    }

    private init(output: String) {
        self.output = output
    }

    private func capture(_ name: String) {
        guard let window = self.window else {
            return
        }
        typealias CaptureFunction = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW), let symbol = dlsym(handle, "CGWindowListCreateImage") else {
            return
        }
        let capture = unsafeBitCast(symbol, to: CaptureFunction.self)
        if let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue() {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: self.output + "/" + name + ".png"))
        }
    }

    private func start() {
        try? FileManager.default.createDirectory(atPath: self.output, withIntermediateDirectories: true)
        let window = Window(contentRect: NSMakeRect(120, 120, 1000, 700), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        let content = View(frame: NSMakeRect(0, 0, 1000, 700))
        window.contentView = content
        if let container = ApiEnvironment.containerURL {
            _ = ColdStartStrings.applyStored(in: container)
        }
        let view = DatabaseUpgradeView(frame: content.bounds)
        content.addSubview(view)
        window.makeKeyAndOrderFront(nil)
        self.window = window
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            self.capture("optimize-0")
            view.setProgress(0.42)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            self.capture("optimize-42")
            view.setProgress(1.0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            self.capture("optimize-100")
            let behind = View(frame: content.bounds)
            behind.backgroundColor = theme.colors.listBackground
            let label = TextView()
            label.update(TextViewLayout(.initialize(string: "Chats", color: theme.colors.text, font: .bold(28))))
            label.setFrameSize(label.textLayout?.layoutSize ?? NSMakeSize(100, 40))
            label.setFrameOrigin(NSMakePoint(40, 40))
            behind.addSubview(label)
            content.addSubview(behind, positioned: .below, relativeTo: content.subviews.first)
            view.dismiss()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.38) {
            self.capture("optimize-dismiss-mid")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.2) {
            self.capture("optimize-dismiss-end")
            let removed = view.superview == nil
            try? (removed ? "PASS the screen is removed after its animation" : "FAIL the screen is still on top").write(toFile: self.output + "/report.txt", atomically: true, encoding: .utf8)
            exit(removed ? 0 : 1)
        }
    }
}

final class PasscodeStrengthWindowLab {
    private let output: String
    private var window: Window?
    private var lab: PasscodeStrengthLab?

    static func runIfRequested() -> Bool {
        guard let output = ProcessInfo.processInfo.environment["TG_PASSCODE_LAB"] else {
            return false
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if ProcessInfo.processInfo.environment["TG_PASSCODE_LAB_DARK"] != nil {
            telegramUpdateTheme(generateTheme(palette: nightAccentPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper()), animated: false)
        } else {
            _ = theme.colors
        }
        let runner = PasscodeStrengthWindowLab(output: output)
        DispatchQueue.main.async {
            runner.start()
        }
        app.run()
        return true
    }

    private init(output: String) {
        self.output = output
    }

    private func capture(_ name: String) {
        guard let window = self.window else {
            return
        }
        typealias CaptureFunction = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW), let symbol = dlsym(handle, "CGWindowListCreateImage") else {
            return
        }
        let capture = unsafeBitCast(symbol, to: CaptureFunction.self)
        if let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue() {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: self.output + "/" + name + ".png"))
        }
    }

    private func start() {
        try? FileManager.default.createDirectory(atPath: self.output, withIntermediateDirectories: true)
        let window = Window(contentRect: NSMakeRect(160, 160, 520, 330), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = theme.colors.listBackground
        guard let lab = PasscodeStrengthLab(environment: telegramLoomUI) else {
            exit(1)
        }
        self.lab = lab
        let controller = lab.controller
        controller._frameRect = NSMakeRect(0, 0, 520, 330)
        window.contentView = controller.view
        controller.viewWillAppear(false)
        controller.viewDidAppear(false)
        window.makeKeyAndOrderFront(nil)
        self.window = window
        let steps: [(Double, String?, String?)] = [
            (0.8, nil, "strength-empty"),
            (0.9, "q", nil),
            (1.02, nil, "strength-weak-mid"),
            (1.8, nil, "strength-weak"),
            (2.0, "x7k2m9p4", nil),
            (2.15, nil, "strength-normal-a"),
            (2.25, nil, "strength-normal-b"),
            (2.35, nil, "strength-normal-c"),
            (3.0, nil, "strength-normal"),
            (3.2, "Kp7=mXq2!r#L", nil),
            (3.35, nil, "strength-strong-a"),
            (3.45, nil, "strength-strong-b"),
            (3.55, nil, "strength-strong-c"),
            (4.2, nil, "strength-strong"),
            (4.4, "", nil),
            (4.46, "q", nil),
            (4.6, nil, "strength-retype-a"),
            (4.75, nil, "strength-retype-b"),
            (4.9, nil, "strength-retype-c"),
            (5.1, nil, "strength-retype-d"),
            (5.5, nil, "strength-retype"),
            (5.8, "Kp7=mXq2!r#L", nil),
            (6.6, "", nil),
            (6.75, nil, "strength-clearing-mid"),
            (7.4, nil, "strength-cleared")
        ]
        for (time, passcode, shot) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + time) {
                if let passcode {
                    self.lab?.set(passcode: passcode)
                }
                if let shot {
                    self.capture(shot)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 7.8) {
            exit(0)
        }
    }
}
#endif
