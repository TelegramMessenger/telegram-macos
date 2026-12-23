import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if os(Linux)
import Synchronization
#endif
import PlatformServices

public final class LinuxGeocoder: PlatformGeocoder {
    public typealias Transport = (URLRequest, @escaping (Data?) -> Void) -> PlatformObservation
    public static let timeout: TimeInterval = 10

    private let endpoint: URL
    private let transport: Transport
    private let decoder: IsolatedService?
    private let schedule: PortalLocation.Schedule
    private let languages: String?

    public init(endpoint: URL, transport: @escaping Transport, decoder: IsolatedService? = nil,
                environment: [String: String] = ProcessInfo.processInfo.environment,
                schedule: @escaping PortalLocation.Schedule = PortalLocation.scheduleOnBackgroundQueue) {
        self.endpoint = endpoint
        self.transport = transport
        self.decoder = decoder
        self.schedule = schedule
        languages = Self.languages(environment)
    }

    private static func languages(_ environment: [String: String]) -> String? {
        let locale = ["LC_ALL", "LC_MESSAGES", "LANG"].lazy.compactMap { environment[$0] }.first { !$0.isEmpty } ?? ""
        guard let own = languageTag(locale) else { return nil }
        let wanted = (environment["LANGUAGE"] ?? "").split(separator: ":").compactMap { languageTag(String($0)) } + [own]
        var tags: [String] = []
        for tag in wanted where !tags.contains(tag) { tags.append(tag) }
        return tags.prefix(10).enumerated().map { $0.offset == 0 ? $0.element : "\($0.element);q=0.\(10 - $0.offset)" }.joined(separator: ",")
    }

    private static func languageTag(_ locale: String) -> String? {
        let parts = locale.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        let fields = (parts.first ?? "").prefix { $0 != "." }.split(separator: "_", omittingEmptySubsequences: false).map(String.init)
        guard let language = fields.first, 2 ... 3 ~= language.count, fields.count <= 2, fields.allSatisfy({ field in
            !field.isEmpty && field.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        }) else { return nil }
        let script = parts.count > 1 ? ["latin": "Latn", "cyrillic": "Cyrl"][parts[1].lowercased()] : nil
        return ([language, script].compactMap { $0 } + fields.dropFirst()).joined(separator: "-")
    }

    public func coordinate(of address: String, completion: @escaping (PlatformCoordinate?) -> Void) -> PlatformObservation {
        guard address.utf8.count <= 1024 else { return GeocoderRequest.rejected(completion) }
        let query = address.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: ", ")
        guard !query.isEmpty, query.rangeOfCharacter(from: .controlCharacters) == nil else { return GeocoderRequest.rejected(completion) }
        return lookup(search, [("q", query), ("limit", "1")], completion)
    }

    public func place(at coordinate: PlatformCoordinate, completion: @escaping (PlatformPlace?) -> Void) -> PlatformObservation {
        lookup(reverse, [("lat", String(coordinate.latitude)), ("lon", String(coordinate.longitude)), ("addressdetails", "1")], completion)
    }

    private func url(_ path: String, _ items: [(String, String)]) -> URL? {
        guard var parts = URLComponents(url: endpoint.appendingPathComponent(path), resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              scheme == "https" || (scheme == "http" && ["127.0.0.1", "[::1]"].contains(host)) else { return nil }
        if let port = parts.port, !(1...65535).contains(port) { return nil }
        parts.queryItems = [URLQueryItem(name: "format", value: "jsonv2")] + items.map { URLQueryItem(name: $0.0, value: $0.1) }
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    private func lookup<T>(_ action: GeocoderOperation<T>, _ items: [(String, String)], _ completion: @escaping (T?) -> Void) -> PlatformObservation {
        guard let url = url(action.path, items) else { return GeocoderRequest.rejected(completion) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.timeout)
        request.httpShouldHandleCookies = false
        request.setValue("Telegram-PlatformLinux", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if let languages { request.setValue(languages, forHTTPHeaderField: "Accept-Language") }
        let pending = GeocoderRequest(completion)
        guard pending.keep(schedule(Self.timeout) { [weak pending] in pending?.finish(nil) }) else { return pending }
        let service = decoder ?? Platform.current.isolatedService(LinuxGeocoderHelper.descriptor)
        pending.keep(transport(request) { [weak pending] data in
            guard let pending, pending.beginDecoding() else { return }
            guard let data, !data.isEmpty, data.count <= action.operation.maximumRequestBytes else { return pending.finish(nil) }
            let handle = service.submit(action.operation.id, payload: data, timeout: Self.timeout) { [weak pending] result in
                pending?.finish((try? result.get()).flatMap(action.read))
            }
            pending.keep(PlatformBlockObservation { withExtendedLifetime(service) { handle.cancel() } })
        })
        return pending
    }
}

private final class GeocoderRequest<T>: PlatformObservation {
    private let lock = NSLock()
    private var completion: ((T?) -> Void)?
    private var observations: [PlatformObservation]? = []
    private var decoding = false

    init(_ completion: @escaping (T?) -> Void) { self.completion = completion }
    deinit { cancel() }

    static func rejected(_ completion: @escaping (T?) -> Void) -> GeocoderRequest {
        let request = GeocoderRequest(completion)
        request.finish(nil)
        return request
    }

    @discardableResult
    func keep(_ observation: PlatformObservation) -> Bool {
        let active = lock.withLock {
            observations?.append(observation)
            return observations != nil
        }
        if !active { observation.cancel() }
        return active
    }

    func beginDecoding() -> Bool {
        lock.withLock {
            guard observations != nil, !decoding else { return false }
            decoding = true
            return true
        }
    }

    func cancel() {
        _ = takeCompletion()
        _ = stop()
    }

    func finish(_ result: T?) {
        guard stop() else { return }
        DispatchQueue.main.async { [weak self] in self?.takeCompletion()?(result) }
    }

    private func takeCompletion() -> ((T?) -> Void)? {
        lock.withLock {
            defer { completion = nil }
            return completion
        }
    }

    private func stop() -> Bool {
        let ended = lock.withLock {
            defer { observations = nil }
            return observations
        }
        guard let ended else { return false }
        ended.forEach { $0.cancel() }
        return true
    }
}

private let maximumResponseBytes = 64 * 1024

private struct GeocoderOperation<T> {
    let path: String
    let operation: IsolatedOperation
    let read: (Data) -> T?

    init(_ path: String, id: UInt32, maximumReplyBytes: Int, read: @escaping (Data) -> T?) {
        self.path = path
        self.read = read
        operation = IsolatedOperation(id: IsolatedOperationID(rawValue: id), maximumRequestBytes: maximumResponseBytes,
                                      maximumReplyBytes: maximumReplyBytes, timeLimit: 2, validateRequest: { !$0.isEmpty },
                                      validateReply: { reply, _ in read(reply) != nil })
    }
}

private let search = GeocoderOperation<PlatformCoordinate>("search", id: 1, maximumReplyBytes: 16) { data in
    IsolatedReader.read(data) { reader in
        guard let point = try PlatformCoordinate(latitude: reader.double(), longitude: reader.double()) else { throw IsolatedFailureCode.malformedInput }
        return point
    }
}

private let reverse = GeocoderOperation<PlatformPlace>("reverse", id: 2, maximumReplyBytes: 5 * (512 + 4)) { data in
    IsolatedReader.read(data) { reader in
        func field() throws -> String? {
            let text = try reader.string(maximum: 512).trimmingCharacters(in: .whitespacesAndNewlines)
            try reader.check(text.rangeOfCharacter(from: .controlCharacters) == nil)
            return text.isEmpty ? nil : text
        }
        let street = try field(), city = try field(), country = try field(), code = try field(), state = try field()
        let countryCode = code.flatMap { text in
            text.count == 2 && text.allSatisfy { $0.isASCII && $0.isLetter } ? text.uppercased() : nil
        }
        try reader.check([street, city, country, countryCode, state].contains { $0 != nil })
        return PlatformPlace(street: street, city: city, country: country, countryCode: countryCode, state: state)
    }
}

public enum LinuxGeocoderHelper {
    public static let descriptor = IsolatedHelper(name: "LinuxGeocoderHelper", operations: [search.operation, reverse.operation])

    private struct Search: Decodable {
        private enum Field: CodingKey { case lat, lon }
        let coordinate: PlatformCoordinate

        init(from decoder: Decoder) throws {
            var matches = try decoder.unkeyedContainer()
            let first = try matches.nestedContainer(keyedBy: Field.self)
            func degrees(_ field: Field) throws -> Double {
                if let text = try? first.decode(String.self, forKey: field), let value = Double(text) { return value }
                return try first.decode(Double.self, forKey: field)
            }
            guard let point = try PlatformCoordinate(latitude: degrees(.lat), longitude: degrees(.lon)) else { throw IsolatedFailureCode.malformedInput }
            coordinate = point
        }
    }

    private struct Place: Decodable {
        let error: String?
        let address: [String: String]
    }

    public static func run(_ request: IsolatedHelperRequest, _ isCancelled: @escaping () -> Bool) -> Result<Data, IsolatedFailureCode> {
        guard !isCancelled() else { return .failure(.cancelled) }
        let decoder = JSONDecoder()
        var writer = IsolatedWriter()
        switch request.operation {
        case search.operation.id:
            guard let coordinate = try? decoder.decode(Search.self, from: request.payload).coordinate else { return .failure(.malformedInput) }
            writer.put(coordinate.latitude)
            writer.put(coordinate.longitude)
        case reverse.operation.id:
            guard let place = try? decoder.decode(Place.self, from: request.payload), place.error == nil else { return .failure(.malformedInput) }
            for keys in [["road", "pedestrian", "footway", "path", "street"], ["city", "town", "village", "hamlet", "municipality", "locality"],
                         ["country"], ["country_code"], ["state", "province", "region"]] {
                let field = keys.lazy.compactMap { place.address[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
                writer.put(field ?? "")
            }
        default: return .failure(.unsupportedInput)
        }
        return .success(writer.data)
    }
}

#if os(Linux)
public extension LinuxGeocoder {
    static func http(_ request: URLRequest, completion: @escaping (Data?) -> Void) -> PlatformObservation {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = timeout
        let transfer = GeocoderTransfer(completion)
        let session = URLSession(configuration: config, delegate: transfer, delegateQueue: nil)
        session.dataTask(with: request).resume()
        return PlatformBlockObservation {
            transfer.cancel()
            session.invalidateAndCancel()
        }
    }
}

private final class GeocoderTransfer: URLSessionDataDelegate {
    private let state: Mutex<(body: Data?, completion: ((Data?) -> Void)?)>

    init(_ completion: @escaping (Data?) -> Void) { state = Mutex((nil, completion)) }
    func isEqual(_ object: Any?) -> Bool { self === object as AnyObject? }
    var hash: Int { ObjectIdentifier(self).hashValue }
    func `self`() -> Self { self }
    func isProxy() -> Bool { false }
    var description: String { "LinuxGeocoder" }

    func cancel() { state.withLock { $0.completion = nil } }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= maximumResponseBytes else {
            return completionHandler(.cancel)
        }
        state.withLock { $0.body = Data() }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let accepted = state.withLock { state in
            guard let count = state.body?.count, data.count <= maximumResponseBytes - count else {
                state.body = nil
                return false
            }
            state.body?.append(data)
            return true
        }
        if !accepted { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (body, completion) = state.withLock { value in
            defer { value = (nil, nil) }
            return value
        }
        session.finishTasksAndInvalidate()
        completion?(error == nil ? body : nil)
    }
}
#endif
