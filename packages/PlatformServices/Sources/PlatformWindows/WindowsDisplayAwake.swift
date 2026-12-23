import PlatformServices

public enum WindowsPowerRequestKind: CaseIterable {
    case system
    case display
}

public protocol WindowsPowerRequest: AnyObject {
    func set(_ kind: WindowsPowerRequestKind) -> Bool
    func clear(_ kind: WindowsPowerRequestKind)
    func close()
}

public final class WindowsDisplayAwake {
    private let makeRequest: (_ reason: String) -> WindowsPowerRequest?

    public init(makeRequest: @escaping (_ reason: String) -> WindowsPowerRequest?) {
        self.makeRequest = makeRequest
    }

    public func request(reason: String) -> PlatformObservation? {
        guard let request = makeRequest(reason) else { return nil }
        let kinds = WindowsPowerRequestKind.allCases
        let held = Array(kinds.prefix { request.set($0) })
        let release = {
            held.reversed().forEach(request.clear)
            request.close()
        }
        guard held.count == kinds.count else {
            release()
            return nil
        }
        return PlatformBlockObservation(release)
    }
}
