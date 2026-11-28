import Foundation
import AVFoundation
import Speech

public enum AIAssistantNativeTranscriber {
    private static let lock = NSLock()
    private static var installing = Set<String>()
    private static var unsupported = Set<String>()

    public static var isSupported: Bool {
        if #available(macOS 26, *) {
            return SpeechTranscriber.isAvailable
        }
        return false
    }

    public static func transcribe(url: URL, language: String, timeout: TimeInterval = 20) -> String? {
        guard #available(macOS 26, *), isSupported, !isUnsupported(language) else {
            return nil
        }
        let semaphore = DispatchSemaphore(value: 0)
        let box = Box()
        Task.detached {
            box.value = await run(url: url, language: language)
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + timeout) == .success else {
            return nil
        }
        return box.value
    }

    private final class Box: @unchecked Sendable {
        var value: String?
    }

    private static func isUnsupported(_ language: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return unsupported.contains(language)
    }

    private static func mark(_ language: String, unsupported value: Bool) {
        lock.lock()
        if value {
            unsupported.insert(language)
        }
        lock.unlock()
    }

    @available(macOS 26, *)
    private static func run(url: URL, language: String) async -> String? {
        let requested = Locale(identifier: language)
        if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) {
            let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
            guard await ready(transcriber, language: language, key: "speech-" + locale.identifier) else {
                return nil
            }
            return await analyze(url: url, module: transcriber, results: transcriber.results.map { ($0.isFinal, String($0.text.characters)) })
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: requested) {
            let transcriber = DictationTranscriber(locale: locale, preset: .longDictation)
            guard await ready(transcriber, language: language, key: "dictation-" + locale.identifier) else {
                return nil
            }
            return await analyze(url: url, module: transcriber, results: transcriber.results.map { ($0.isFinal, String($0.text.characters)) })
        }
        mark(language, unsupported: true)
        return nil
    }

    @available(macOS 26, *)
    private static func ready(_ module: any SpeechModule, language: String, key: String) async -> Bool {
        switch await AssetInventory.status(forModules: [module]) {
        case .installed:
            return true
        case .unsupported:
            mark(language, unsupported: true)
            return false
        case .supported, .downloading:
            install(module, key: key)
            return false
        @unknown default:
            return false
        }
    }

    @available(macOS 26, *)
    private static func analyze<Results: AsyncSequence>(url: URL, module: any SpeechModule, results: Results) async -> String? where Results.Element == (Bool, String) {
        do {
            let file = try AVAudioFile(forReading: url)
            let analyzer = SpeechAnalyzer(modules: [module])
            async let collected = results.reduce(into: "") { text, result in
                if result.0 {
                    text += result.1
                }
            }
            if let end = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            return try await collected.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    private static func finishInstall(_ key: String) {
        lock.lock()
        installing.remove(key)
        lock.unlock()
    }

    @available(macOS 26, *)
    private static func install(_ module: any SpeechModule, key: String) {
        lock.lock()
        let started = installing.insert(key).inserted
        lock.unlock()
        guard started else {
            return
        }
        Task.detached {
            if let request = try? await AssetInventory.assetInstallationRequest(supporting: [module]) {
                try? await request.downloadAndInstall()
            }
            finishInstall(key)
        }
    }
}
