import AVFoundation
import CoreImage
import Foundation
import ImageIO
import Vision

extension ToolCatalog {
    public static let media = ToolService(id: "media", instructions: "The Mac's own on-device AI (Vision, NaturalLanguage, Translation, Speech, Apple Intelligence): exact text in photos (any language), QR codes and barcodes, documents with tables and lists, objects, faces, people and animals, photo quality, video frames over time, names and language of text, translation, speech to text and a small private model. Fast and private: nothing leaves the Mac. Right now: \(OnDeviceAI.summary).", unavailable: "media analysis is not available in this mode", timeout: 300, parallel: true, tools: [
        tool("analyze_image", "Read an image with the Mac's Vision framework: all text in reading order (screenshots, receipts, documents, signs, any language), QR/barcode payloads, scene and object labels, faces, people, animals, document outline and main colors; boxes are [x, y, width, height] fractions from the top-left. Use it before describing an image or quoting text from it; use vision_analyze after for open-ended visual questions.", ["images": ["type": "array", "items": ["type": "string"], "description": "Up to 4 image paths in your VM."]], required: ["images"]),
        tool("analyze_video", "Understand a video with the Mac's AVFoundation, Vision and Speech: duration, resolution, frame rate, codecs, evenly spaced frames with timestamps, labels and on-screen text, and what is said (on-device speech to text).", ["path": ["type": "string", "description": "Video path in your VM, up to 200 MB."], "frames": ["type": "integer", "minimum": 1, "maximum": 16, "description": "Frames to sample, 10 by default."], "language": ["type": "string", "description": "Spoken language like en-US or ru-RU; the Mac's language by default."], "transcribe": ["type": "boolean", "description": "Transcribe the speech, true by default."]], required: ["path"]),
        tool("transcribe_audio", "Turn speech in an audio or video file into text on the Mac, with timestamps.", ["path": ["type": "string", "description": "Audio or video path in your VM, up to 200 MB."], "language": ["type": "string", "description": "Spoken language like en-US or ru-RU; the Mac's language by default."]], required: ["path"]),
        tool("analyze_text", "Detect the language of text and the people, places and organizations it names, with a sentiment score from -1 to 1.", ["text": ["type": "string"]], required: ["text"]),
        tool("translate", "Translate text on the Mac (private, offline) between languages the user downloaded in macOS.", ["text": ["type": "string"], "to": ["type": "string", "description": "Target language like en, ru, de, es."], "from": ["type": "string", "description": "Source language; detected when left out."]], required: ["text", "to"]),
        tool("ask_on_device", "Ask the Mac's private Apple Intelligence model for a quick summary, classification or extraction over some text. Small model: keep tasks simple.", ["prompt": ["type": "string"], "context": ["type": "string", "description": "Text to work on."]], required: ["prompt"])
    ])
}

public enum MediaAnalyzer {
    static let cutMark = " [cut]"
    public struct Options {
        public var text = true
        public var accurate = true
        public var labels = 10
        public var details = true

        public init() {}

        public static let frame: Options = {
            var options = Options()
            options.labels = 5
            options.details = false
            return options
        }()

        public static let brief: Options = {
            var options = Options()
            options.labels = 6
            return options
        }()
    }

    static let textLimit = 6000

    static func number(_ value: Double, places: Int = 2) -> NSNumber {
        guard value.isFinite else {
            return 0
        }
        return NSDecimalNumber(string: String(format: "%.\(places)f", value))
    }

    static func round2(_ value: CGFloat) -> NSNumber {
        return number(Double(value))
    }

    static func box(_ rect: CGRect) -> [NSNumber] {
        return [round2(rect.minX), round2(1 - rect.maxY), round2(rect.width), round2(rect.height)]
    }

    public static let pixelLimit = 40_000_000
    public static let sideLimit = 16_384

    public static func pixelSize(data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) as? [CFString: Any], let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, width > 0, height > 0 else {
            return nil
        }
        return (width, height)
    }

    public static func image(data: Data, limit: Int = pixelLimit) -> (image: CGImage, orientation: CGImagePropertyOrientation)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) as? [CFString: Any], let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, width > 0, height > 0, Double(width) * Double(height) <= Double(limit) else {
            return nil
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: false, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), sideLimit)]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let raw = (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        return (image, CGImagePropertyOrientation(rawValue: raw) ?? .up)
    }

    public static func analyze(data: Data, options: Options = Options(), worker: MediaWorker = .shared) -> [String: Any]? {
        if let viaWorker = worker.image(data, options: options) {
            return viaWorker
        }
        return analyzeHere(data: data, options: options)
    }

    static func analyzeHere(data: Data, options: Options) -> [String: Any]? {
        guard let decoded = image(data: data) else {
            return nil
        }
        return analyze(decoded.image, orientation: decoded.orientation, options: options)
    }

    public static func analyze(_ image: CGImage, orientation: CGImagePropertyOrientation = .up, options: Options = Options()) -> [String: Any] {
        let rotated = [.left, .right, .leftMirrored, .rightMirrored].contains(orientation)
        var result: [String: Any] = ["width": rotated ? image.height : image.width, "height": rotated ? image.width : image.height]
        let textRequest = VNRecognizeTextRequest()
        textRequest.recognitionLevel = options.accurate ? .accurate : .fast
        textRequest.usesLanguageCorrection = true
        textRequest.automaticallyDetectsLanguage = true
        let classify = VNClassifyImageRequest()
        let barcodes = VNDetectBarcodesRequest()
        let faces = VNDetectFaceRectanglesRequest()
        let humans = VNDetectHumanRectanglesRequest()
        let animals = VNRecognizeAnimalsRequest()
        let document = VNDetectDocumentSegmentationRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        let bodies = VNDetectHumanBodyPoseRequest()
        let hands = VNDetectHumanHandPoseRequest()
        hands.maximumHandCount = 6
        var requests: [VNRequest] = []
        if options.text {
            requests.append(textRequest)
        }
        if options.labels > 0 {
            requests.append(classify)
        }
        if options.details {
            requests += [barcodes, faces, humans, animals, document, saliency, bodies, hands]
        }
        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
        for request in requests {
            try? handler.perform([request])
        }
        if options.text {
            let lines = (textRequest.results ?? []).compactMap { observation -> (CGRect, String)? in
                guard let text = observation.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                    return nil
                }
                return (observation.boundingBox, text)
            }
            let text = readingOrder(lines).joined(separator: "\n")
            if !text.isEmpty {
                result["text"] = text.count > textLimit ? String(text.prefix(textLimit)) + "…" : text
                if options.details {
                    let insight = OnDeviceAI.analyzeText(text, sentiment: false)
                    if let language = insight["language"] {
                        result["text_language"] = language
                    }
                    if let entities = insight["entities"] {
                        result["text_entities"] = entities
                    }
                    if lines.count >= 4, let document = OnDeviceAI.document(image, orientation: orientation) {
                        result["document_structure"] = document
                    }
                }
            }
        }
        if options.labels > 0 {
            let labels = (classify.results ?? []).filter { $0.confidence >= 0.1 }.sorted { $0.confidence > $1.confidence }.prefix(options.labels).map { "\($0.identifier.replacingOccurrences(of: "_", with: " ")) \(round2(CGFloat($0.confidence)))" }
            if !labels.isEmpty {
                result["labels"] = Array(labels)
            }
        }
        guard options.details else {
            return result
        }
        var codes: [[String: Any]] = []
        for observation in barcodes.results ?? [] {
            guard let payload = observation.payloadStringValue, !codes.contains(where: { $0["payload"] as? String == payload }) else {
                continue
            }
            codes.append(["type": observation.symbology.rawValue.replacingOccurrences(of: "VNBarcodeSymbology", with: ""), "payload": payload])
        }
        if !codes.isEmpty {
            result["barcodes"] = codes
        }
        let faceBoxes = (faces.results ?? []).map { box($0.boundingBox) }
        if !faceBoxes.isEmpty {
            result["faces"] = ["count": faceBoxes.count, "boxes": Array(faceBoxes.prefix(8))]
        }
        let people = (humans.results ?? []).count
        if people > 0 {
            result["people"] = people
        }
        let found = (animals.results ?? []).compactMap { observation -> [String: Any]? in
            guard let label = observation.labels.first else {
                return nil
            }
            return ["label": label.identifier, "confidence": round2(CGFloat(label.confidence)), "box": box(observation.boundingBox)]
        }
        if !found.isEmpty {
            result["animals"] = found
        }
        if let outline = document.results?.first, outline.confidence >= 0.8 {
            result["document"] = box(outline.boundingBox)
        }
        let poses = (bodies.results ?? []).count
        if poses > 0 {
            result["body_poses"] = poses
        }
        let handCount = (hands.results ?? []).count
        if handCount > 0 {
            result["hands"] = handCount
        }
        let salient = (saliency.results?.first?.salientObjects ?? []).prefix(3).map { box($0.boundingBox) }
        if !salient.isEmpty {
            result["focus"] = Array(salient)
        }
        if let quality = OnDeviceAI.aesthetics(image, orientation: orientation) {
            result["quality"] = quality
        }
        let palette = colors(image)
        if !palette.isEmpty {
            result["colors"] = palette
        }
        return result
    }

    static func readingOrder(_ lines: [(CGRect, String)]) -> [String] {
        let sorted = lines.sorted { $0.0.midY > $1.0.midY }
        var rows: [[(CGRect, String)]] = []
        for line in sorted {
            if let last = rows.last?.first, abs(last.0.midY - line.0.midY) < min(last.0.height, line.0.height) * 0.5 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.map { row in row.sorted { $0.0.minX < $1.0.minX }.map(\.1).joined(separator: " ") }
    }

    static func colors(_ image: CGImage) -> [String] {
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return []
        }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        var buckets: [Int: (count: Int, r: Int, g: Int, b: Int)] = [:]
        for index in stride(from: 0, to: pixels.count, by: 4) where pixels[index + 3] > 128 {
            let r = Int(pixels[index]), g = Int(pixels[index + 1]), b = Int(pixels[index + 2])
            let key = (r / 64) << 4 | (g / 64) << 2 | (b / 64)
            let current = buckets[key] ?? (0, 0, 0, 0)
            buckets[key] = (current.count + 1, current.r + r, current.g + g, current.b + b)
        }
        let total = buckets.values.reduce(0) { $0 + $1.count }
        return buckets.values.sorted { $0.count > $1.count }.prefix(3).filter { total > 0 && Double($0.count) / Double(total) >= 0.08 }.map {
            String(format: "#%02x%02x%02x", $0.r / $0.count, $0.g / $0.count, $0.b / $0.count)
        }
    }

    static func blocking<T>(timeout: TimeInterval, _ operation: @escaping () async throws -> T) -> T? {
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox<T>()
        Task.detached {
            box.value = try? await operation()
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + timeout) == .success else {
            return nil
        }
        return box.value
    }

    public static func video(url: URL, frames: Int = 10, options: Options = .frame, timeout: TimeInterval = 240, transcribe: Bool = false, language: String? = nil, worker: MediaWorker = .shared) -> Result<[String: Any], HarnessFailure> {
        if let viaWorker = worker.video(url: url, frames: frames, options: options, timeout: timeout, transcribe: transcribe, language: language) {
            return viaWorker
        }
        return videoHere(url: url, frames: frames, options: options, timeout: timeout, transcribe: transcribe, language: language)
    }

    static func videoHere(url: URL, frames: Int, options: Options, timeout: TimeInterval, transcribe: Bool, language: String?) -> Result<[String: Any], HarnessFailure> {
        let asset = AVURLAsset(url: url)
        guard let info = blocking(timeout: 30, { () async throws -> (CMTime, [AVAssetTrack], [AVAssetTrack]) in
            let duration = try await asset.load(.duration)
            let video = try await asset.loadTracks(withMediaType: .video)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            return (duration, video, audio)
        }) else {
            return .failure(HarnessFailure("couldn't read the video"))
        }
        let seconds = info.0.seconds.isFinite ? info.0.seconds : 0
        var result: [String: Any] = ["duration": MediaAnalyzer.number(seconds, places: 1), "has_audio": !info.2.isEmpty]
        guard let track = info.1.first else {
            result["note"] = "no video track"
            return .success(result)
        }
        if let details = blocking(timeout: 30, { () async throws -> (CGSize, CGAffineTransform, Float, [CMFormatDescription]) in
            (try await track.load(.naturalSize), try await track.load(.preferredTransform), try await track.load(.nominalFrameRate), try await track.load(.formatDescriptions))
        }) {
            let size = details.0.applying(details.1)
            result["width"] = Int(abs(size.width))
            result["height"] = Int(abs(size.height))
            result["fps"] = MediaAnalyzer.number(Double(details.2), places: 1)
            if let format = details.3.first {
                result["codec"] = fourCC(CMFormatDescriptionGetMediaSubType(format))
            }
        }
        if let audio = info.2.first, let formats = blocking(timeout: 10, { try await audio.load(.formatDescriptions) }), let format = formats.first {
            result["audio_codec"] = fourCC(CMFormatDescriptionGetMediaSubType(format))
        }
        let count = min(max(frames, 1), 16)
        guard seconds > 0 else {
            return .success(result)
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        let tolerance = CMTime(seconds: min(1, seconds / Double(count * 2)), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        let deadline = Date().addingTimeInterval(timeout)
        var sampled: [[String: Any]] = []
        var seen = Set<String>()
        for index in 0..<count {
            guard Date() < deadline else {
                result["truncated"] = true
                break
            }
            let time = CMTime(seconds: seconds * (Double(index) + 0.5) / Double(count), preferredTimescale: 600)
            guard let frame = blocking(timeout: 20, { try await generator.image(at: time) }) else {
                continue
            }
            var entry = analyze(frame.image, options: options)
            entry.removeValue(forKey: "width")
            entry.removeValue(forKey: "height")
            if let text = entry["text"] as? String {
                if seen.contains(text) {
                    entry["text"] = "(same text as before)"
                } else {
                    seen.insert(text)
                }
            }
            entry["at"] = MediaAnalyzer.number(frame.actualTime.seconds, places: 1)
            sampled.append(entry)
        }
        result["frames"] = sampled
        if transcribe, !info.2.isEmpty {
            let remaining = deadline.timeIntervalSinceNow
            if seconds > 1200 {
                result["speech"] = "not transcribed: longer than 20 minutes; use transcribe_audio"
            } else if remaining < 20 {
                result["speech"] = "not transcribed: out of time; use transcribe_audio"
            } else {
                switch OnDeviceAI.transcribe(url, language: language, timeout: remaining) {
                case let .success(speech):
                    result["speech"] = speech
                case let .failure(error):
                    result["speech"] = "not transcribed: \(error.message)"
                }
            }
        }
        return .success(result)
    }

    static func fourCC(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xff) }
        let text = String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? ""
        return text.allSatisfy({ $0.isASCII && !$0.isNewline }) && !text.isEmpty ? text : String(code)
    }

    public static func brief(_ upload: Upload) -> String? {
        if upload.mimeType.hasPrefix("image/") {
            guard let result = analyze(data: upload.data, options: .brief) else {
                return nil
            }
            return brief(result)
        }
        guard upload.mimeType.hasPrefix("video/") else {
            return nil
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("harness-brief-\(upload.id)").appendingPathExtension((upload.name as NSString).pathExtension.isEmpty ? "mp4" : (upload.name as NSString).pathExtension)
        guard (try? upload.data.write(to: url)) != nil else {
            return nil
        }
        defer { try? FileManager.default.removeItem(at: url) }
        guard case let .success(result) = video(url: url, frames: 3, options: .frame, timeout: 8) else {
            return nil
        }
        return brief(result)
    }

    public static func brief(_ result: [String: Any], limit: Int = 600) -> String {
        var parts: [String] = []
        if let duration = result["duration"] as? Double {
            var line = "video \(duration)s"
            if let width = result["width"] as? Int, let height = result["height"] as? Int {
                line += ", \(width)×\(height)"
            }
            if result["has_audio"] as? Bool == true {
                line += ", with sound"
            }
            parts.append(line)
        }
        if let codes = result["barcodes"] as? [[String: Any]], !codes.isEmpty {
            parts.append("codes: " + codes.compactMap { $0["payload"] as? String }.joined(separator: " | "))
        }
        var labels = (result["labels"] as? [String]) ?? []
        var texts = (result["text"] as? String).map { [$0] } ?? []
        for frame in (result["frames"] as? [[String: Any]]) ?? [] {
            labels += (frame["labels"] as? [String]) ?? []
            if let text = frame["text"] as? String, !text.hasPrefix("(") {
                texts.append(text)
            }
        }
        var names: [String] = []
        for label in labels {
            let name = label.split(separator: " ").dropLast().joined(separator: " ")
            if !name.isEmpty, !names.contains(name) {
                names.append(name)
            }
        }
        if !names.isEmpty {
            parts.append("looks like: " + names.prefix(6).joined(separator: ", "))
        }
        if let faces = (result["faces"] as? [String: Any])?["count"] as? Int {
            parts.append("\(faces) face\(faces == 1 ? "" : "s")")
        }
        if let animals = result["animals"] as? [[String: Any]], !animals.isEmpty {
            parts.append("animals: " + animals.compactMap { $0["label"] as? String }.joined(separator: ", "))
        }
        let text = texts.joined(separator: " / ").replacingOccurrences(of: "\n", with: " / ")
        let head = parts.joined(separator: "; ")
        if !text.isEmpty {
            let room = max(80, limit - head.count - 10 - MediaAnalyzer.cutMark.count)
            parts.append("text: \"" + (text.count > room ? String(text.prefix(room)) + MediaAnalyzer.cutMark : text) + "\"")
        }
        let line = parts.joined(separator: "; ")
        return line.count > limit ? String(line.prefix(limit)) + MediaAnalyzer.cutMark : line
    }

    public static func briefs(_ uploads: [Upload], timeout: TimeInterval = 4) -> [String: String] {
        let media = uploads.filter { $0.mimeType.hasPrefix("image/") || $0.mimeType.hasPrefix("video/") }
        guard !media.isEmpty else {
            return [:]
        }
        let lock = NSLock()
        var briefs: [String: String] = [:]
        let group = DispatchGroup()
        for upload in media {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                if let brief = MediaBriefCache.shared.brief(upload) {
                    lock.lock()
                    briefs[upload.id] = brief
                    lock.unlock()
                }
                group.leave()
            }
        }
        _ = group.wait(timeout: .now() + timeout)
        lock.lock()
        defer { lock.unlock() }
        return briefs
    }
}

final class ResultBox<T>: @unchecked Sendable {
    var value: T?
}

final class MediaBriefCache {
    static let shared = MediaBriefCache()

    private let lock = NSLock()
    private var briefs: [String: String] = [:]

    func brief(_ upload: Upload) -> String? {
        let key = upload.mimeType + "|" + InjectionGuard.fingerprint(upload.data)
        lock.lock()
        if let cached = briefs[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        guard let brief = MediaAnalyzer.brief(upload), !brief.isEmpty else {
            return nil
        }
        lock.lock()
        if briefs.count > 200 {
            briefs.removeAll()
        }
        briefs[key] = brief
        lock.unlock()
        return brief
    }
}

final class MediaToolHandler: ToolHandler {
    static let imageLimit = 20 * 1024 * 1024
    static let videoLimit = 200 * 1024 * 1024
    static let chunkLimit = 32 * 1024 * 1024

    private let journal: Journal
    private let directory: URL
    private let lock = NSLock()

    init(journal: Journal, directory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("harness-media", isDirectory: true)) {
        self.journal = journal
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        sweep()
    }

    func call(_ tool: String, body: Data) -> ToolReply {
        let arguments = ToolArguments(body)
        switch tool {
        case "analyze_image":
            return analyzeImages(arguments)
        case "video_chunk":
            return chunk(arguments)
        case "analyze_video":
            return analyzeVideo(arguments)
        case "transcribe_audio":
            return transcribeAudio(arguments)
        case "analyze_text":
            let text = arguments.trimmed("text")
            return text.isEmpty ? .fail("text is required") : .ok(OnDeviceAI.analyzeText(text))
        case "translate":
            return ToolReply.from(OnDeviceAI.translate(arguments.string("text"), to: arguments.trimmed("to"), from: arguments.optionalString("from"))) { $0 }
        case "ask_on_device":
            return ToolReply.from(OnDeviceAI.ask(arguments.string("prompt"), context: arguments.optionalString("context"))) { $0 }
        default:
            return .fail("unknown media action")
        }
    }

    private func analyzeImages(_ arguments: ToolArguments) -> ToolReply {
        guard let items = arguments["image_data"] as? [[String: Any]], !items.isEmpty else {
            return .fail("images is required: up to 4 image paths in your VM")
        }
        let started = Date()
        var results: [[String: Any]] = []
        for item in items.prefix(4) {
            let name = item["name"] as? String ?? "image"
            guard let encoded = item["data"] as? String, let data = Data(base64Encoded: encoded), data.count <= MediaToolHandler.imageLimit else {
                results.append(["name": name, "error": "unreadable image data"])
                continue
            }
            guard var result = MediaAnalyzer.analyze(data: data) else {
                results.append(["name": name, "error": "not an image the Mac can decode"])
                continue
            }
            result["name"] = name
            results.append(result)
        }
        journal.log("media", String(format: "analyze_image: %d image(s) in %.1fs", results.count, Date().timeIntervalSince(started)))
        let payload: [String: Any] = results.count == 1 ? results[0] : ["images": results]
        return .ok(payload)
    }

    static func validToken(_ token: String) -> Bool {
        return token.count >= 8 && token.count <= 64 && token.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    private func file(_ token: String) -> URL {
        return directory.appendingPathComponent(token)
    }

    private func chunk(_ arguments: ToolArguments) -> ToolReply {
        let token = arguments.string("upload")
        guard MediaToolHandler.validToken(token), let offset = arguments.int("offset"), offset >= 0, let encoded = arguments["data"] as? String, let data = Data(base64Encoded: encoded), data.count <= MediaToolHandler.chunkLimit else {
            return .fail("bad video chunk")
        }
        guard offset <= MediaToolHandler.videoLimit - data.count else {
            return .fail("videos are at most 200 MB")
        }
        lock.lock()
        defer { lock.unlock() }
        let url = file(token)
        if offset == 0 {
            sweep()
            try? FileManager.default.removeItem(at: url)
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else {
            return .fail("upload \(token) was not started")
        }
        defer { try? handle.close() }
        guard (try? handle.seekToEnd()) == UInt64(offset) else {
            return .fail("video chunk out of order")
        }
        handle.write(data)
        return .ok(["received": offset + data.count])
    }

    private func staged(_ arguments: ToolArguments) -> Result<URL, HarnessFailure> {
        let token = arguments.string("upload")
        guard MediaToolHandler.validToken(token) else {
            return .failure(HarnessFailure("path is required: a file path in your VM"))
        }
        let name = arguments.optionalString("name") ?? "file"
        let stored = file(token)
        let ext = (name as NSString).pathExtension
        let url = stored.appendingPathExtension(ext.isEmpty ? "mp4" : ext)
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: url)
        guard (try? FileManager.default.moveItem(at: stored, to: url)) != nil else {
            return .failure(HarnessFailure("the file upload didn't arrive"))
        }
        return .success(url)
    }

    private func transcribeAudio(_ arguments: ToolArguments) -> ToolReply {
        let url: URL
        switch staged(arguments) {
        case let .success(value):
            url = value
        case let .failure(error):
            return .fail(error.message)
        }
        defer { try? FileManager.default.removeItem(at: url) }
        let started = Date()
        let result = OnDeviceAI.transcribe(url, language: arguments.optionalString("language"))
        journal.log("media", String(format: "transcribe_audio in %.1fs", Date().timeIntervalSince(started)))
        return ToolReply.from(result) { $0 }
    }

    private func analyzeVideo(_ arguments: ToolArguments) -> ToolReply {
        let url: URL
        switch staged(arguments) {
        case let .success(value):
            url = value
        case let .failure(error):
            return .fail(error.message)
        }
        let name = arguments.optionalString("name") ?? "video"
        defer { try? FileManager.default.removeItem(at: url) }
        let started = Date()
        let result = MediaAnalyzer.video(url: url, frames: arguments.int("frames") ?? 10, transcribe: arguments.bool("transcribe") ?? true, language: arguments.optionalString("language"))
        journal.log("media", String(format: "analyze_video: %@ in %.1fs", name, Date().timeIntervalSince(started)))
        return ToolReply.from(result) { value -> Any in
            var value = value
            value["name"] = name
            return value
        }
    }

    static var folderLimit = 600 * 1024 * 1024

    func sweep() {
        let old = Date().addingTimeInterval(-3600)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let items = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        var kept: [(url: URL, date: Date, size: Int)] = []
        for item in items {
            let values = try? item.resourceValues(forKeys: Set(keys))
            let date = values?.contentModificationDate ?? .distantPast
            if date < old {
                try? FileManager.default.removeItem(at: item)
            } else {
                kept.append((item, date, values?.fileSize ?? 0))
            }
        }
        var total = kept.reduce(0) { $0 + $1.size }
        let settled = Date().addingTimeInterval(-600)
        for item in kept.sorted(by: { $0.date < $1.date }) where total > MediaToolHandler.folderLimit && item.date < settled {
            try? FileManager.default.removeItem(at: item.url)
            total -= item.size
        }
    }
}
