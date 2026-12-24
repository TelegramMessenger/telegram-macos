import Foundation

public final class DesktopWebLoaders {
    private let loaders: [String: PlatformWebViewSetup.Loader]
    private var loads: [Int: PlatformObservation?] = [:]
    private var count = 0

    public init(_ setup: PlatformWebViewSetup) {
        loaders = Dictionary(setup.loaders.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
    }

    public func serve(_ address: String, _ answer: @escaping (PlatformWebResponse?) -> Void) {
        guard let url = URL(string: address), let loader = url.scheme.flatMap({ loaders[$0.lowercased()] }) else { return answer(nil) }
        count += 1
        let id = count
        loads[id] = .some(nil)
        let observation = loader(url, PlatformReply(fallback: .failure(PlatformWebLoadError.cancelled)) { [weak self] result in
            self?.loads.removeValue(forKey: id)
            answer(try? result.get())
        })
        if loads[id] != nil { loads[id] = observation }
    }

    public func cancel() {
        let open = loads.values
        loads = [:]
        for case let load? in open { load.cancel() }
    }
}
