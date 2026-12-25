import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxGeocoderTests: XCTestCase {
    private let endpoint = URL(string: "https://geo.invalid:8443/api/")!
    private let coordinate = PlatformCoordinate(latitude: 12.25, longitude: -34.5)!
    private let place = PlatformPlace(street: "Test Road", city: "Example", country: "Sample", countryCode: "GB", state: "District")
    private let searchJSON = #"[{"lat":"12.25","lon":"-34.5"}]"#
    private let reverseJSON = #"{"address":{"road":" Test Road ","house_number":"5","city":"Example","town":"Other","country":"Sample","country_code":"gb","state":"District"}}"#
    private let decoder = HeadlessIsolatedHelpers.service(LinuxGeocoderHelper.descriptor, work: LinuxGeocoderHelper.run)
    private var requests: [URLRequest] = []
    private var response: Data?
    private lazy var geocoder: PlatformGeocoder = LinuxGeocoder(endpoint: endpoint, transport: { [unowned self] request, reply in
        self.requests.append(request)
        reply(self.response)
        return PlatformBlockObservation {}
    }, decoder: decoder)

    private func check<T: Equatable>(_ expected: T?, file: StaticString = #filePath, line: UInt = #line,
                                     _ start: (@escaping (T?) -> Void) -> PlatformObservation) {
        let done = expectation(description: "lookup")
        let request = start { result in
            XCTAssertTrue(Thread.isMainThread, file: file, line: line)
            XCTAssertEqual(result, expected, file: file, line: line)
            done.fulfill()
        }
        withExtendedLifetime(request) { wait(for: [done], timeout: 3) }
    }

    private func query(_ path: String) throws -> [String: String] {
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.timeoutInterval, LinuxGeocoder.timeout)
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-store")
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.host, endpoint.host)
        XCTAssertEqual(url.port, endpoint.port)
        XCTAssertEqual(url.path, "/api/" + path)
        XCTAssertNil(url.fragment)
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        var values: [String: String] = [:]
        for item in items { values[item.name] = item.value }
        XCTAssertEqual(values.count, items.count)
        return values
    }

    func testMultilineSearch() throws {
        response = Data(searchJSON.utf8)
        check(coordinate) { geocoder.coordinate(of: "  Test Road\r\n\n Example  ", completion: $0) }
        XCTAssertEqual(try query("search"), ["format": "jsonv2", "limit": "1", "q": "Test Road, Example"])
    }

    func testReservedCharactersStayInOneQueryItem() throws {
        response = Data(searchJSON.utf8)
        let address = "Café + Дом &lat=9% #5"
        check(coordinate) { geocoder.coordinate(of: address, completion: $0) }
        XCTAssertEqual(try query("search")["q"], address)
        XCTAssertTrue(try XCTUnwrap(requests.first?.url?.absoluteString).contains("%2B"))
    }

    func testReverseAddress() throws {
        response = Data(reverseJSON.utf8)
        check(place) { geocoder.place(at: coordinate, completion: $0) }
        XCTAssertEqual(try query("reverse"), ["format": "jsonv2", "lat": "12.25", "lon": "-34.5", "addressdetails": "1"])
    }

    func testPlacesAreNamedInTheLanguageOfTheSession() {
        let sessions: [([String: String], String?)] = [
            (["LANG": "de_DE.UTF-8"], "de-DE"),
            (["LANG": "EN_us.UTF-8"], "en-US"),
            (["LANG": "sr-Latn-RS"], "sr-Latn-RS"),
            (["LANG": "zh-Hant-TW"], "zh-Hant-TW"),
            (["LANG": "de_DE.UTF-8", "LC_MESSAGES": "pt_BR.UTF-8"], "pt-BR"),
            (["LANG": "de_DE.UTF-8", "LC_MESSAGES": "pt_BR.UTF-8", "LC_ALL": "uk_UA"], "uk-UA"),
            (["LANG": "sr_RS.UTF-8@latin", "LC_ALL": ""], "sr-Latn-RS"),
            (["LANG": "en_US_ABCD.UTF-8@latin"], "en-Latn-US-abcd"),
            (["LANG": "de_DE.UTF-8", "LANGUAGE": "sr-Latn-RS:en-US"], "sr-Latn-RS,en-US;q=0.9,de-DE;q=0.8"),
            (["LANG": "EN_us.UTF-8", "LANGUAGE": "en-US:EN_us:fr"], "en-US,fr;q=0.9"),
            (["LANG": "de_AT.UTF-8", "LANGUAGE": "de_AT:de::en"], "de-AT,de;q=0.9,en;q=0.8"),
            (["LANG": "sr_RS.UTF-8@cyrillic"], "sr-Cyrl-RS"),
            (["LANG": "C.UTF-8", "LANGUAGE": "de"], nil), (["LANG": "POSIX"], nil), (["LANG": "de\r\nX: y"], nil),
            (["LANG": "en--US"], nil), (["LANG": "en-u"], nil), (["LANG": "english_US"], nil), ([:], nil),
        ]
        for (environment, languages) in sessions {
            response = Data(reverseJSON.utf8)
            let provider = LinuxGeocoder(endpoint: endpoint, transport: { [unowned self] request, reply in
                self.requests.append(request)
                reply(self.response)
                return PlatformBlockObservation {}
            }, decoder: decoder, environment: environment)
            check(place) { provider.place(at: coordinate, completion: $0) }
            check(nil as PlatformCoordinate?) { provider.coordinate(of: "Test", completion: $0) }
            XCTAssertEqual(requests.suffix(2).map { $0.value(forHTTPHeaderField: "Accept-Language") }, [languages, languages], "\(environment)")
        }
    }

    func testPartialAddressesUseLocalityFallbacksAndOnlyTwoLetterCountryCodes() {
        for key in ["town", "village", "hamlet", "municipality"] {
            response = Data(#"{"address":{"city":"  ","\#(key)":"Hill","country_code":"nZ","region":"East","pedestrian":"Walk"}}"#.utf8)
            let expected = PlatformPlace(street: "Walk", city: "Hill", country: nil, countryCode: "NZ", state: "East")
            check(expected) { geocoder.place(at: coordinate, completion: $0) }
        }
        for code in ["usa", "1x", "ß", ""] {
            response = Data(#"{"address":{"country":"Sample","country_code":"\#(code)"}}"#.utf8)
            check(PlatformPlace(street: nil, city: nil, country: "Sample", countryCode: nil, state: nil)) {
                geocoder.place(at: coordinate, completion: $0)
            }
        }
    }

    func testBadQueriesAndEndpointsNeverReachTheTransport() {
        for address in [" \n\r\t", "a\u{0}b", String(repeating: "ñ", count: 513)] {
            check(nil as PlatformCoordinate?) { geocoder.coordinate(of: address, completion: $0) }
        }
        XCTAssertTrue(requests.isEmpty)
        for text in ["file:///tmp/", "http://geo.invalid/", "https://name@geo.invalid/", "https://geo.invalid/?q=extra", "https://geo.invalid/#fragment", "https://geo.invalid:70000/"] {
            let provider = LinuxGeocoder(endpoint: URL(string: text)!, transport: { _, reply in
                XCTFail("Unexpected network request")
                reply(nil)
                return PlatformBlockObservation {}
            })
            check(nil as PlatformPlace?) { provider.place(at: coordinate, completion: $0) }
        }
    }

    func testSearchRejectsMalformedAndOutOfRangeCoordinates() {
        for json in ["", "[", "[]", "{}", "[null]", #"[{"lat":true,"lon":"2"}]"#, #"[{"lat":"1"}]"#,
                     #"[{"lat":"NaN","lon":"0"}]"#, #"[{"lat":"0","lon":"inf"}]"#,
                     #"[{"lat":"90.01","lon":"0"}]"#, #"[{"lat":"0","lon":"-181"}]"#] {
            response = Data(json.utf8)
            check(nil as PlatformCoordinate?) { geocoder.coordinate(of: "Test", completion: $0) }
        }
        response = Data(#"[{"lat":"-90","lon":"180"},{"lat":"1","lon":"2"}]"#.utf8)
        check(PlatformCoordinate(latitude: -90, longitude: 180)) { geocoder.coordinate(of: "Test", completion: $0) }
    }

    func testCompatibleEndpointsMayReturnNumbersForTheBestMatch() {
        response = Data(#"[{"lat":12.25,"lon":-34.5},{"lat":"1","lon":"2"}]"#.utf8)
        check(coordinate) { geocoder.coordinate(of: "Test", completion: $0) }
    }

    func testReverseRejectsEmptyMalformedAndOversizedReplies() {
        for json in ["{", "[]", #"{"error":"no coverage"}"#, #"{"error":"refused","address":{"city":"Test"}}"#, #"{"address":{}}"#, #"{"address":{"city":42}}"#,
                     #"{"address":{"postcode":"1","country_code":"ZZZ"}}"#, #"{"address":{"road":"bad\u0000road"}}"#,
                     #"{"address":{"city":"\#(String(repeating: "x", count: 513))"}}"#, reverseJSON + String(repeating: " ", count: 65536)] {
            response = Data(json.utf8)
            check(nil as PlatformPlace?) { geocoder.place(at: coordinate, completion: $0) }
        }
    }

    func testUnavailableOrInvalidHelperReplyNeverFallsBackToParsingJSON() {
        let helpers = HeadlessIsolatedHelpers()
        for answer in [HeadlessIsolatedHelpers.Answer.crash, .unchecked(Data(repeating: 0, count: 15))] {
            helpers.handle(LinuxGeocoderHelper.descriptor.name) { _, reply in reply(answer) }
            let service = IsolatedTransport(helper: LinuxGeocoderHelper.descriptor, backend: helpers)
            let provider = LinuxGeocoder(endpoint: endpoint, transport: { [searchJSON] _, reply in
                reply(Data(searchJSON.utf8))
                return PlatformBlockObservation {}
            }, decoder: service)
            check(nil as PlatformCoordinate?) { provider.coordinate(of: "Test", completion: $0) }
        }
    }

    private final class ManualTransport {
        var reply: ((Data?) -> Void)?
        var expire: (() -> Void)?
        var stops = 0
        var timerStops = 0

        func send(_ request: URLRequest, _ reply: @escaping (Data?) -> Void) -> PlatformObservation {
            self.reply = reply
            return PlatformBlockObservation { self.stops += 1; reply(nil) }
        }

        func schedule(_ delay: TimeInterval, _ expire: @escaping () -> Void) -> PlatformObservation {
            XCTAssertEqual(delay, LinuxGeocoder.timeout)
            self.expire = expire
            return PlatformBlockObservation { self.timerStops += 1 }
        }
    }

    func testTimeoutCancelsTransportAndIgnoresLateReplies() {
        let network = ManualTransport()
        let provider = LinuxGeocoder(endpoint: endpoint, transport: network.send, decoder: decoder, schedule: network.schedule)
        check(nil as PlatformPlace?) { callback in
            let request = provider.place(at: coordinate, completion: callback)
            network.expire?()
            network.reply?(Data(reverseJSON.utf8))
            network.expire?()
            return request
        }
        XCTAssertEqual(network.stops, 1)
        XCTAssertEqual(network.timerStops, 1)
    }

    func testFirstTransportReplyWinsEvenWhileDecoding() {
        let network = ManualTransport()
        let provider = LinuxGeocoder(endpoint: endpoint, transport: network.send, decoder: decoder, schedule: network.schedule)
        check(coordinate) { callback in
            let request = provider.coordinate(of: "Test", completion: callback)
            network.reply?(Data(searchJSON.utf8))
            network.reply?(nil)
            return request
        }
        XCTAssertEqual(network.stops, 1)
        XCTAssertEqual(network.timerStops, 1)
    }

    func testObservationKeepsDecoderAliveAfterProviderIsReleased() {
        let started = expectation(description: "decoding")
        let resume = DispatchSemaphore(value: 0)
        var provider: PlatformGeocoder? = LinuxGeocoder(endpoint: endpoint, transport: { [searchJSON] _, reply in
            reply(Data(searchJSON.utf8))
            return PlatformBlockObservation {}
        }, decoder: HeadlessIsolatedHelpers.service(LinuxGeocoderHelper.descriptor) { request, cancelled in
            started.fulfill()
            guard resume.wait(timeout: .now() + 2) == .success else { return .failure(.cancelled) }
            return LinuxGeocoderHelper.run(request, cancelled)
        })
        check(coordinate) { completion in
            let request = provider!.coordinate(of: "Test", completion: completion)
            wait(for: [started], timeout: 2)
            provider = nil
            resume.signal()
            return request
        }
    }

    func testCancellingDuringDecodingFreesTheHelperForTheNextLookup() {
        let helpers = HeadlessIsolatedHelpers()
        let decoding = expectation(description: "decoding")
        helpers.handle(LinuxGeocoderHelper.descriptor.name) { [searchJSON] request, answer in
            if request.payload == Data(searchJSON.utf8) {
                decoding.fulfill()
            } else if let payload = try? LinuxGeocoderHelper.run(request, { false }).get() {
                answer(.reply(payload))
            }
        }
        let service = IsolatedTransport(helper: LinuxGeocoderHelper.descriptor, backend: helpers)
        let network = ManualTransport()
        let provider = LinuxGeocoder(endpoint: endpoint, transport: network.send, decoder: service, schedule: network.schedule)
        let first = provider.coordinate(of: "Test") { _ in XCTFail("Cancelled lookup delivered") }
        network.reply?(Data(searchJSON.utf8))
        wait(for: [decoding], timeout: 2)
        first.cancel()
        check(place) { callback in
            let second = provider.place(at: coordinate, completion: callback)
            network.reply?(Data(reverseJSON.utf8))
            return second
        }
        XCTAssertEqual(helpers.launchCount(of: LinuxGeocoderHelper.descriptor.name), 1)
        XCTAssertEqual(network.stops, 2)
    }

    func testConcurrentFailureAndTimeoutCompleteOnce() throws {
        let network = ManualTransport()
        let provider = LinuxGeocoder(endpoint: endpoint, transport: network.send, decoder: decoder, schedule: network.schedule)
        var results: [PlatformCoordinate?] = []
        let request = provider.coordinate(of: "Test") { results.append($0) }
        let reply = try XCTUnwrap(network.reply), expire = try XCTUnwrap(network.expire)
        DispatchQueue.concurrentPerform(iterations: 32) { index in
            if index.isMultiple(of: 2) { reply(nil) } else { expire() }
        }
        let drained = expectation(description: "main queue")
        DispatchQueue.main.async { drained.fulfill() }
        withExtendedLifetime(request) { wait(for: [drained], timeout: 2) }
        XCTAssertEqual(results, [nil])
        XCTAssertEqual(network.stops, 1)
        XCTAssertEqual(network.timerStops, 1)
    }

    func testCancellationAndReleaseSuppressPendingAndQueuedReplies() {
        for replied in [false, true] {
            let network = ManualTransport()
            let provider = LinuxGeocoder(endpoint: endpoint, transport: network.send, decoder: decoder, schedule: network.schedule)
            var stopsAtRelease: Int?
            var request: PlatformObservation? = provider.coordinate(of: "Test") { [capture = PlatformBlockObservation { stopsAtRelease = network.stops }] _ in
                withExtendedLifetime(capture) { XCTFail("Cancelled lookup delivered") }
            }
            if replied {
                network.reply?(nil)
                request?.cancel()
                request?.cancel()
            }
            request = nil
            XCTAssertEqual(stopsAtRelease, replied ? 1 : 0)
            network.reply?(Data(searchJSON.utf8))
            network.expire?()
            XCTAssertEqual(network.stops, 1)
            XCTAssertEqual(network.timerStops, 1)
        }
        let drained = expectation(description: "main queue")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
    }
}
