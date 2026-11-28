import AVFoundation
import Foundation
import FoundationModels
import NaturalLanguage
import Speech
import Translation
import Vision

public enum OnDeviceAI {
    public static func language(_ text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage, language != .undetermined else {
            return nil
        }
        return language.rawValue
    }

    public static func entities(_ text: String, limit: Int = 12) -> [String: [String]] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var found: [String: [String]] = [:]
        let names: [NLTag: String] = [.personalName: "people", .placeName: "places", .organizationName: "organizations"]
        var total = 0
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
            guard let tag, let key = names[tag] else {
                return true
            }
            let name = String(text[range])
            if !(found[key] ?? []).contains(name) {
                found[key, default: []].append(name)
                total += 1
            }
            return total < limit
        }
        return found
    }

    public static func sentiment(_ text: String) -> Double? {
        let tagger = NLTagger(tagSchemes: [.sentimentScore])
        tagger.string = text
        let (tag, _) = tagger.tag(at: text.startIndex, unit: .paragraph, scheme: .sentimentScore)
        guard let raw = tag?.rawValue, let score = Double(raw) else {
            return nil
        }
        return MediaAnalyzer.number(score).doubleValue
    }

    public static func analyzeText(_ text: String, sentiment includeSentiment: Bool = true) -> [String: Any] {
        var result: [String: Any] = [:]
        let sample = String(text.prefix(20_000))
        if let language = language(sample) {
            result["language"] = language
        }
        let entities = entities(sample)
        if !entities.isEmpty {
            result["entities"] = entities
        }
        if includeSentiment, let score = sentiment(String(sample.prefix(4000))) {
            result["sentiment"] = score
        }
        return result
    }

    static func blocking<T>(timeout: TimeInterval, _ operation: @escaping () async throws -> T) -> Result<T, HarnessFailure> {
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox<Result<T, HarnessFailure>>()
        Task.detached {
            do {
                box.value = .success(try await operation())
            } catch let failure as HarnessFailure {
                box.value = .failure(failure)
            } catch {
                box.value = .failure(HarnessFailure(error.localizedDescription))
            }
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + timeout) == .success, let value = box.value else {
            return .failure(HarnessFailure("timed out"))
        }
        return value
    }

    public static func document(_ image: CGImage, orientation: CGImagePropertyOrientation) -> [String: Any]? {
        guard #available(macOS 26.0, *) else {
            return nil
        }
        guard case let .success(observations) = blocking(timeout: 30, { try await RecognizeDocumentsRequest().perform(on: image, orientation: orientation) }), let document = observations.first?.document else {
            return nil
        }
        var result: [String: Any] = [:]
        if let title = document.title?.transcript.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            result["title"] = title
        }
        let tables = document.tables.prefix(3).map { table -> [[String]] in
            let rows = table.rows.prefix(30).map { row in row.prefix(12).map { $0.content.text.transcript.trimmingCharacters(in: .whitespacesAndNewlines) } }
            let width = rows.map(\.count).max() ?? 0
            let used = (0..<width).filter { column in rows.contains { column < $0.count && !$0[column].isEmpty } }
            return rows.map { row in used.map { $0 < row.count ? row[$0] : "" } }
        }
        if !tables.isEmpty {
            result["tables"] = Array(tables)
        }
        let lists = document.lists.prefix(3).map { list in list.items.prefix(30).map { $0.itemString.trimmingCharacters(in: .whitespacesAndNewlines) } }
        if !lists.isEmpty {
            result["lists"] = Array(lists)
        }
        if document.paragraphs.count > 1 {
            result["paragraphs"] = document.paragraphs.count
        }
        return result.isEmpty ? nil : result
    }

    public static func aesthetics(_ image: CGImage, orientation: CGImagePropertyOrientation) -> [String: Any]? {
        guard #available(macOS 15.0, *) else {
            return nil
        }
        guard case let .success(observation) = blocking(timeout: 20, { try await CalculateImageAestheticsScoresRequest().perform(on: image, orientation: orientation) }) else {
            return nil
        }
        return ["score": MediaAnalyzer.number(Double(observation.overallScore)), "utility": observation.isUtility]
    }

    public static var translationAvailable: Bool {
        if #available(macOS 26.4, *) {
            return true
        }
        return false
    }

    public static func translate(_ text: String, to target: String, from source: String?) -> Result<[String: Any], HarnessFailure> {
        guard #available(macOS 26.4, *) else {
            return .failure(HarnessFailure("On-device translation needs macOS 26.4 or later."))
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !target.isEmpty else {
            return .failure(HarnessFailure("text and to are required"))
        }
        let detected = source.flatMap { $0.isEmpty ? nil : $0 } ?? language(trimmed)
        guard let detected else {
            return .failure(HarnessFailure("couldn't detect the text's language; pass from"))
        }
        let from = Locale.Language(identifier: detected)
        let to = Locale.Language(identifier: target)
        return blocking(timeout: 60) { () async throws -> [String: Any] in
            let status = await LanguageAvailability().status(from: from, to: to)
            switch status {
            case .installed:
                break
            case .supported:
                throw HarnessFailure("The \(detected)→\(target) translation languages aren't downloaded on this Mac. Ask the user to add them in System Settings → General → Language & Region → Translation Languages.")
            default:
                throw HarnessFailure("The Mac can't translate \(detected)→\(target).")
            }
            let session = TranslationSession(installedSource: from, target: to)
            let response = try await session.translate(trimmed)
            return ["from": detected, "to": target, "text": response.targetText]
        }
    }

    public static var speechAvailable: Bool {
        if #available(macOS 26.0, *) {
            return SpeechTranscriber.isAvailable
        }
        return false
    }

    public static func transcribe(_ url: URL, language: String?, timeout: TimeInterval = 240) -> Result<[String: Any], HarnessFailure> {
        guard #available(macOS 26.0, *) else {
            return .failure(HarnessFailure("On-device transcription needs macOS 26 or later."))
        }
        guard SpeechTranscriber.isAvailable else {
            return .failure(HarnessFailure("On-device speech recognition isn't available on this Mac."))
        }
        return blocking(timeout: timeout) { () async throws -> [String: Any] in
            let requested = Locale(identifier: language.flatMap { $0.isEmpty ? nil : $0 } ?? Locale.current.identifier)
            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) else {
                throw HarnessFailure("On-device transcription doesn't support \(requested.identifier).")
            }
            let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await request.downloadAndInstall()
            }
            let audioURL = try await audioFile(for: url)
            defer {
                if audioURL != url {
                    try? FileManager.default.removeItem(at: audioURL)
                }
            }
            let file = try AVAudioFile(forReading: audioURL)
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let collector = Task { () -> [(Double, String)] in
                var parts: [(Double, String)] = []
                for try await result in transcriber.results {
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        parts.append((result.range.start.seconds, text))
                    }
                }
                return parts
            }
            if let end = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            let parts = try await collector.value
            let text = parts.map(\.1).joined(separator: " ")
            var result: [String: Any] = ["language": locale.identifier, "text": text.count > 12_000 ? String(text.prefix(12_000)) + "…" : text]
            result["segments"] = parts.prefix(40).map { ["at": MediaAnalyzer.number($0.0, places: 1), "text": $0.1] }
            return result
        }
    }

    static func audioFile(for url: URL) async throws -> URL {
        if (try? AVAudioFile(forReading: url)) != nil {
            return url
        }
        let asset = AVURLAsset(url: url)
        guard !(try await asset.loadTracks(withMediaType: .audio)).isEmpty else {
            throw HarnessFailure("no audio track")
        }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("harness-audio-\(UUID().uuidString).m4a")
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw HarnessFailure("couldn't extract the audio")
        }
        try await export.export(to: output, as: .m4a)
        return output
    }

    public static var modelStatus: String {
        guard #available(macOS 26.0, *) else {
            return "needs macOS 26"
        }
        switch SystemLanguageModel.default.availability {
        case .available:
            return "available"
        case let .unavailable(reason):
            switch reason {
            case .deviceNotEligible:
                return "this Mac doesn't support Apple Intelligence"
            case .appleIntelligenceNotEnabled:
                return "Apple Intelligence is turned off in System Settings"
            case .modelNotReady:
                return "the Apple Intelligence model is still downloading"
            @unknown default:
                return "Apple Intelligence is unavailable"
            }
        @unknown default:
            return "Apple Intelligence is unavailable"
        }
    }

    public static func ask(_ prompt: String, context: String?) -> Result<[String: Any], HarnessFailure> {
        guard #available(macOS 26.0, *) else {
            return .failure(HarnessFailure("The on-device model needs macOS 26 or later."))
        }
        let status = modelStatus
        guard status == "available" else {
            return .failure(HarnessFailure("The on-device model is unavailable: \(status)."))
        }
        let question = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else {
            return .failure(HarnessFailure("prompt is required"))
        }
        let material = (context ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return blocking(timeout: 90) { () async throws -> [String: Any] in
            let session = LanguageModelSession(instructions: "Answer briefly and precisely. Use only the given context when it is provided.")
            let input = material.isEmpty ? question : "Context:\n\(String(material.prefix(12_000)))\n\nTask: \(question)"
            let response = try await session.respond(to: input)
            return ["answer": response.content]
        }
    }

    public static func supports(language code: String) -> Bool {
        guard #available(macOS 26.0, *) else {
            return false
        }
        let base = code.split(separator: "-").first.map(String.init) ?? code
        return SystemLanguageModel.default.supportedLanguages.contains { $0.languageCode?.identifier == base }
    }

    public static func respond(instructions: String, prompt: String, timeout: TimeInterval) -> Result<String, HarnessFailure> {
        guard #available(macOS 26.0, *) else {
            return .failure(HarnessFailure("needs macOS 26"))
        }
        let status = modelStatus
        guard status == "available" else {
            return .failure(HarnessFailure(status))
        }
        return blocking(timeout: timeout) { () async throws -> String in
            let session = LanguageModelSession(instructions: instructions)
            return try await session.respond(to: prompt).content
        }
    }

    public static var summary: String {
        var parts = ["text, QR/barcodes, objects, faces and documents in images and video frames: available", "language, names and sentiment of text: available"]
        parts.append("translation: \(translationAvailable ? "available for languages downloaded on the Mac" : "needs macOS 26.4")")
        parts.append("speech transcription: \(speechAvailable ? "available" : "unavailable")")
        parts.append("on-device model (ask_on_device): \(modelStatus)")
        return parts.joined(separator: "; ")
    }
}
