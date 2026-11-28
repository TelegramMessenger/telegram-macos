import Foundation
import Speech

@available(macOS 26.0, *)
public actor DictationAssets {
    public static let shared = DictationAssets()
    public static let progressInterval: UInt64 = 1_000_000_000

    private enum State {
        case acquiring(Int, Task<Void, Error>, Int)
        case reserved(Int)
        case releasing(Int, Task<Void, Never>)
    }

    private var generation = 0
    private var states: [String: State] = [:]

    public init() {
    }

    public static func readiness(_ kind: DictationEngineKind, locale: Locale) async -> DictationEngineReadiness {
        guard AppleAnalyzerRecognizer.isAvailable(kind) else {
            return .unsupported(DictationEnginePlan.appleUnavailable)
        }
        switch await AssetInventory.status(forModules: [AppleAnalyzerRecognizer.module(kind, locale: locale)]) {
        case .installed:
            return .ready
        case .downloading:
            return .downloading(0)
        case .supported:
            return .needsDownload
        case .unsupported:
            return .unsupported(DictationEnginePlan.appleUnavailable)
        @unknown default:
            return .unsupported(DictationEnginePlan.appleUnavailable)
        }
    }

    public func install(_ kind: DictationEngineKind, locale: Locale, progress: @escaping @Sendable (Double) -> Void) async throws {
        let module = AppleAnalyzerRecognizer.module(kind, locale: locale)
        let status = await AssetInventory.status(forModules: [module])
        guard status == .supported || status == .downloading else {
            return
        }
        try await makeRoom(for: locale)
        try await acquire(locale)
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) else {
            return
        }
        let reporter = Task {
            while !Task.isCancelled {
                progress(request.progress.fractionCompleted)
                try? await Task.sleep(nanoseconds: Self.progressInterval)
            }
        }
        defer { reporter.cancel() }
        try await request.downloadAndInstall()
        progress(1)
    }

    func makeRoom(for locale: Locale) async throws {
        let wanted = locale.language.maximalIdentifier
        var reserved = await AssetInventory.reservedLocales
        guard !reserved.contains(where: { $0.language.maximalIdentifier == wanted }) else {
            return
        }
        while reserved.count >= AssetInventory.maximumReservedLocales {
            guard let victim = reserved.first(where: { states[$0.identifier(.bcp47)] == nil }) ?? reserved.first else {
                return
            }
            _ = await AssetInventory.release(reservedLocale: victim)
            reserved = await AssetInventory.reservedLocales
            if reserved.contains(where: { $0.identifier(.bcp47) == victim.identifier(.bcp47) }) {
                return
            }
        }
    }

    public func acquire(_ locale: Locale) async throws {
        let key = locale.identifier(.bcp47)
        while true {
            switch states[key] {
            case nil:
                generation += 1
                let current = generation
                let acquisition = Task {
                    _ = try await AssetInventory.reserve(locale: locale)
                }
                states[key] = .acquiring(current, acquisition, 1)
                try await finishAcquisition(acquisition, generation: current, key: key)
                return
            case .reserved(let references):
                states[key] = .reserved(references + 1)
                return
            case .acquiring(let current, let acquisition, let references):
                states[key] = .acquiring(current, acquisition, references + 1)
                try await finishAcquisition(acquisition, generation: current, key: key)
                return
            case .releasing(let current, let release):
                await release.value
                if case .releasing(let generation, _) = states[key], generation == current {
                    states[key] = nil
                }
            }
        }
    }

    private func finishAcquisition(_ acquisition: Task<Void, Error>, generation current: Int, key: String) async throws {
        do {
            try await acquisition.value
            if case .acquiring(let generation, _, let references) = states[key], generation == current {
                states[key] = .reserved(references)
            }
        } catch {
            if case .acquiring(let generation, _, _) = states[key], generation == current {
                states[key] = nil
            }
            throw error
        }
    }

    public func release(_ locale: Locale) async {
        let key = locale.identifier(.bcp47)
        guard case .reserved(let references) = states[key] else {
            return
        }
        if references > 1 {
            states[key] = .reserved(references - 1)
            return
        }
        generation += 1
        let current = generation
        let release = Task {
            _ = await AssetInventory.release(reservedLocale: locale)
        }
        states[key] = .releasing(current, release)
        await release.value
        if case .releasing(let generation, _) = states[key], generation == current {
            states[key] = nil
        }
    }
}
