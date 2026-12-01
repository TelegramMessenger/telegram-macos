import Foundation

public struct SmallModelRouter {
    public static let onDeviceTimeout: TimeInterval = 4

    public var onDevice: ((String, String, TimeInterval) -> Result<String, HarnessFailure>)?
    public var supportsLanguage: (String) -> Bool
    public var detectLanguage: (String) -> String?
    public var main: (String, String) -> Result<String, HarnessFailure>
    public var journal: Journal?
    public var now: () -> Date = Date.init

    public init(onDevice: ((String, String, TimeInterval) -> Result<String, HarnessFailure>)?, supportsLanguage: @escaping (String) -> Bool, detectLanguage: @escaping (String) -> String?, main: @escaping (String, String) -> Result<String, HarnessFailure>, journal: Journal? = nil) {
        self.onDevice = onDevice
        self.supportsLanguage = supportsLanguage
        self.detectLanguage = detectLanguage
        self.main = main
        self.journal = journal
    }

    public enum Route: String {
        case onDevice = "on device"
        case main = "main model"
    }

    public func run(job: String, system: String, user: String, input: String, accept: (String) -> String?) -> (result: Result<String, HarnessFailure>, route: Route) {
        let language = detectLanguage(input)
        if let onDevice {
            if let language, !supportsLanguage(language) {
                journal?.log("router", "\(job): the on-device model doesn't support \(language); using the main model")
            } else {
                let started = now()
                switch onDevice(system, user, SmallModelRouter.onDeviceTimeout) {
                case let .success(raw):
                    let elapsed = String(format: "%.1f", now().timeIntervalSince(started))
                    if let value = accept(raw), sameLanguage(value, as: language) {
                        journal?.log("router", "\(job) served on device in \(elapsed)s")
                        return (.success(value), .onDevice)
                    }
                    journal?.log("router", "\(job): the on-device answer was unusable after \(elapsed)s; using the main model")
                case let .failure(error):
                    journal?.log("router", "\(job): on device failed (\(error.message)); using the main model")
                }
            }
        }
        let started = now()
        let result = main(system, user).flatMap { raw -> Result<String, HarnessFailure> in
            accept(raw).map { .success($0) } ?? .failure(HarnessFailure("the model didn't give a usable answer"))
        }
        if case .success = result {
            journal?.log("router", "\(job) served by the main model in \(String(format: "%.1f", now().timeIntervalSince(started)))s")
        }
        return (result, .main)
    }

    func sameLanguage(_ value: String, as input: String?) -> Bool {
        guard let input, value.split(whereSeparator: \.isWhitespace).count >= 2, let output = detectLanguage(value) else {
            return true
        }
        return base(output) == base(input)
    }

    private func base(_ code: String) -> String {
        return code.split(separator: "-").first.map(String.init) ?? code
    }
}
