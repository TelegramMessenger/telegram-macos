import Dispatch
import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest

final class WindowsGeocoderTests: XCTestCase {
    private final class FakeHost: WindowsGeocoderHost {
        var reverseCalls: [(coordinate: PlatformCoordinate, languageTag: String?)] = []
        var forwardCalls: [(address: String, languageTag: String?)] = []
        var reverseReplies: [(WindowsMapLocationResult) -> Void] = []
        var forwardReplies: [(WindowsMapLocationResult) -> Void] = []
        var stops = 0
        var immediateResult: WindowsMapLocationResult?

        func findLocations(
            at coordinate: PlatformCoordinate,
            languageTag: String?,
            reply: @escaping (WindowsMapLocationResult) -> Void
        ) -> PlatformObservation {
            reverseCalls.append((coordinate, languageTag))
            reverseReplies.append(reply)
            if let immediate = immediateResult { reply(immediate) }
            return PlatformBlockObservation { [weak self] in self?.stops += 1 }
        }

        func findLocations(
            for address: String,
            languageTag: String?,
            reply: @escaping (WindowsMapLocationResult) -> Void
        ) -> PlatformObservation {
            forwardCalls.append((address, languageTag))
            forwardReplies.append(reply)
            if let immediate = immediateResult { reply(immediate) }
            return PlatformBlockObservation { [weak self] in self?.stops += 1 }
        }
    }

    private let host = FakeHost()
    private let coordinate = PlatformCoordinate(latitude: 47.6062, longitude: -122.3321)!
    private var timers: [Int: (delay: TimeInterval, action: () -> Void)] = [:]
    private var lastTimer = 0

    private func makeGeocoder(
        languages: [String] = ["en-US"],
        onMain: @escaping (@escaping () -> Void) -> Void = { $0() }
    ) -> WindowsGeocoder {
        WindowsGeocoder(
            host: host,
            preferredLanguages: languages,
            schedule: { [unowned self] delay, action in
                self.lastTimer += 1
                let id = self.lastTimer
                self.timers[id] = (delay, action)
                return PlatformBlockObservation { [weak self] in self?.timers[id] = nil }
            },
            onMain: onMain
        )
    }

    func testStatusValuesMatchWinRT() {
        XCTAssertEqual(
            [
                WindowsMapLocationStatus.success,
                .unknownError,
                .invalidCredentials,
                .badLocation,
                .indexFailure,
                .networkFailure,
                .notSupported,
            ].map(\.rawValue),
            [0, 1, 2, 3, 4, 5, 6]
        )
    }

    func testReverseGeocodingMapsAddressSanitizesControlsAndCombinesStreetNumber() {
        let geocoder = makeGeocoder(languages: ["pt_br"])
        var places: [PlatformPlace?] = []
        let token = geocoder.place(at: coordinate) { places.append($0) }
        XCTAssertEqual(host.reverseCalls.count, 1)
        XCTAssertEqual(host.reverseCalls.first?.coordinate, coordinate)
        XCTAssertEqual(host.reverseCalls.first?.languageTag, "pt-BR")
        XCTAssertEqual(timers.values.map(\.delay), [WindowsGeocoder.timeout])
        let address = WindowsMapAddress(
            street: "  Main\0\u{0301}\tSt  ",
            streetNumber: " 42\r\n ",
            town: "  Seattle  ",
            region: " WA\u{0007} ",
            country: " United   States ",
            countryCode: " us "
        )
        host.reverseReplies[0](.success([WindowsMapLocation(latitude: 47.6, longitude: -122.3, address: address)]))
        host.reverseReplies[0](.success([]))
        withExtendedLifetime(token) {}
        XCTAssertEqual(
            places,
            [PlatformPlace(street: "Main\u{0301} St 42", city: "Seattle", country: "United States", countryCode: "US", state: "WA")]
        )
        XCTAssertEqual(host.stops, 1)
        XCTAssertTrue(timers.isEmpty)
    }

    func testStreetNumberDoesNotDuplicateWhenAlreadyPresentAndRequiresStreet() {
        let geocoder = makeGeocoder()
        let cases: [(WindowsMapAddress, String?)] = [
            (WindowsMapAddress(street: "Main St 42", streetNumber: "42", town: "X"), "Main St 42"),
            (WindowsMapAddress(street: "42 Main St", streetNumber: "42", town: "X"), "42 Main St"),
            (WindowsMapAddress(street: "42nd Ave", streetNumber: "42", town: "X"), "42nd Ave 42"),
            (WindowsMapAddress(street: "Main St", streetNumber: "", town: "X"), "Main St"),
            (WindowsMapAddress(street: "", streetNumber: "42", town: "X"), nil),
        ]
        for (index, pair) in cases.enumerated() {
            var got: PlatformPlace?
            let token = geocoder.place(at: coordinate) { got = $0 }
            host.reverseReplies[index](.success([WindowsMapLocation(address: pair.0)]))
            withExtendedLifetime(token) {}
            XCTAssertEqual(got?.street, pair.1)
        }
    }

    func testDistrictFallbackCountryCodeValidationAndEmptyAddresses() {
        let geocoder = makeGeocoder()
        var first: PlatformPlace?
        let token1 = geocoder.place(at: coordinate) { first = $0 }
        host.reverseReplies[0](.success([
            WindowsMapLocation(address: WindowsMapAddress()),
            WindowsMapLocation(address: WindowsMapAddress(district: "Shibuya", country: "Japan", countryCode: "jP")),
        ]))
        withExtendedLifetime(token1) {}
        XCTAssertEqual(first, PlatformPlace(street: nil, city: "Shibuya", country: "Japan", countryCode: "JP", state: nil))

        for badCode in ["USA", "1A", "ß", "a\u{0301}b", ""] {
            var place: PlatformPlace?
            let token = geocoder.place(at: coordinate) { place = $0 }
            host.reverseReplies.last?(.success([WindowsMapLocation(address: WindowsMapAddress(country: "Sample", countryCode: badCode))]))
            withExtendedLifetime(token) {}
            XCTAssertEqual(place, PlatformPlace(street: nil, city: nil, country: "Sample", countryCode: nil, state: nil))
        }

        var emptyResult: PlatformPlace? = PlatformPlace(street: nil, city: "x", country: nil, countryCode: nil, state: nil)
        let tokenEmpty = geocoder.place(at: coordinate) { emptyResult = $0 }
        host.reverseReplies.last?(.success([WindowsMapLocation(address: WindowsMapAddress(street: " \0\u{07} ", countryCode: "ZZZ"))]))
        withExtendedLifetime(tokenEmpty) {}
        XCTAssertNil(emptyResult)
    }

    func testForwardGeocodingNormalizesAddressAndSkipsInvalidOrEmptyCoordinates() {
        let geocoder = makeGeocoder(languages: ["sr_latn_rs"])
        var results: [PlatformCoordinate?] = []
        let token = geocoder.coordinate(of: "  Test\tRoad\r\n\n Example  ") { results.append($0) }
        XCTAssertEqual(host.forwardCalls.map(\.address), ["Test Road, Example"])
        XCTAssertEqual(host.forwardCalls.map(\.languageTag), ["sr-Latn-RS"])
        host.forwardReplies[0](.success([
            WindowsMapLocation(latitude: nil, longitude: nil),
            WindowsMapLocation(latitude: 91, longitude: 0),
            WindowsMapLocation(latitude: .nan, longitude: 10),
            WindowsMapLocation(latitude: 0, longitude: -181),
            WindowsMapLocation(latitude: 50.45, longitude: 30.52),
        ]))
        withExtendedLifetime(token) {}
        XCTAssertEqual(results, [PlatformCoordinate(latitude: 50.45, longitude: 30.52)])
        XCTAssertEqual(host.stops, 1)
        XCTAssertTrue(timers.isEmpty)
    }

    func testBadAddressesNeverReachHost() {
        let geocoder = makeGeocoder()
        for bad in ["", " \r\n\t ", "a\0b", "a\0\u{0301}b", "a\u{7F}b", String(repeating: "ñ", count: 513)] {
            var answers: [PlatformCoordinate?] = []
            let token = geocoder.coordinate(of: bad) { answers.append($0) }
            withExtendedLifetime(token) {}
            XCTAssertEqual(answers, [nil])
        }
        XCTAssertTrue(host.forwardCalls.isEmpty)
        XCTAssertTrue(timers.isEmpty)
    }

    func testNonSuccessStatusReturnsNilEvenWithLocations() {
        let geocoder = makeGeocoder()
        for status in [1, 2, 3, 4, 5, 6, 99] as [Int32] {
            var answer: PlatformCoordinate? = coordinate
            let token = geocoder.coordinate(of: "Seattle") { answer = $0 }
            host.forwardReplies.last?(WindowsMapLocationResult(status: status, locations: [WindowsMapLocation(latitude: 1, longitude: 2)]))
            withExtendedLifetime(token) {}
            XCTAssertNil(answer)
        }
    }

    func testLanguageTagSelectionAndNormalization() {
        let cases: [([String], String?)] = [
            (["en-US"], "en-US"),
            (["", "C", "POSIX", "und", "zh_HANS_cn"], "zh-Hans-CN"),
            (["es-419"], "es-419"),
            (["DE"], "de"),
            (["en-US-x-twain"], "en-US-x-twain"),
            (["en-x", "en--US", "en\0US", "fr-💬", "root", String(repeating: "a", count: 86)], nil),
            ([], nil),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(makeGeocoder(languages: input).languageTag, expected, "\(input)")
        }
    }

    func testTimeoutCancelsHostAndIgnoresLateReply() throws {
        let geocoder = makeGeocoder()
        var answers: [PlatformPlace?] = []
        let token = geocoder.place(at: coordinate) { answers.append($0) }
        try XCTUnwrap(timers.values.first).action()
        host.reverseReplies[0](.success([WindowsMapLocation(address: WindowsMapAddress(town: "Late"))]))
        withExtendedLifetime(token) {}
        XCTAssertEqual(answers, [nil])
        XCTAssertEqual(host.stops, 1)
        XCTAssertTrue(timers.isEmpty)
    }

    func testSynchronousReplyClosesHostObservationImmediately() {
        host.immediateResult = .success([WindowsMapLocation(latitude: 10, longitude: 20)])
        let geocoder = makeGeocoder()
        var answers: [PlatformCoordinate?] = []
        let token = geocoder.coordinate(of: "Here") { answers.append($0) }
        withExtendedLifetime(token) {}
        XCTAssertEqual(answers, [PlatformCoordinate(latitude: 10, longitude: 20)])
        XCTAssertEqual(host.stops, 1)
        XCTAssertTrue(timers.isEmpty)
    }

    func testCancellationAndReleaseSuppressPendingAndQueuedCallbacks() {
        var queued: [() -> Void] = []
        let geocoder = makeGeocoder(onMain: { queued.append($0) })
        var token: PlatformObservation? = geocoder.coordinate(of: "Seattle") { _ in XCTFail("cancelled") }
        host.forwardReplies[0](.success([WindowsMapLocation(latitude: 1, longitude: 2)]))
        token?.cancel()
        token = nil
        XCTAssertEqual(host.stops, 1)
        XCTAssertTrue(timers.isEmpty)
        while !queued.isEmpty { queued.removeFirst()() }

        var stopsAtRelease: Int?
        var dropped: PlatformObservation? = geocoder.place(at: coordinate) { [capture = PlatformBlockObservation { stopsAtRelease = self.host.stops }] _ in
            withExtendedLifetime(capture) { XCTFail("released") }
        }
        XCTAssertNotNil(dropped)
        dropped = nil
        XCTAssertEqual(stopsAtRelease, 2)
        XCTAssertEqual(host.stops, 2)
        XCTAssertTrue(timers.isEmpty)
        host.reverseReplies[0](.success([WindowsMapLocation(address: WindowsMapAddress(town: "City"))]))
        while !queued.isEmpty { queued.removeFirst()() }
    }

    func testConcurrentReplyAndTimeoutCompleteExactlyOnceOnMain() throws {
        let geocoder = makeGeocoder(onMain: { DispatchQueue.main.async(execute: $0) })
        var results: [PlatformCoordinate?] = []
        let done = expectation(description: "completed")
        let token = geocoder.coordinate(of: "Race") { value in
            XCTAssertTrue(Thread.isMainThread)
            results.append(value)
            done.fulfill()
        }
        let reply = try XCTUnwrap(host.forwardReplies.first)
        let expire = try XCTUnwrap(timers.values.first).action
        DispatchQueue.concurrentPerform(iterations: 32) { index in
            if index.isMultiple(of: 2) {
                reply(.success([WindowsMapLocation(latitude: 1, longitude: 2)]))
            } else {
                expire()
            }
        }
        withExtendedLifetime(token) { wait(for: [done], timeout: 2) }
        let drained = expectation(description: "drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(host.stops, 1)
        XCTAssertTrue(timers.isEmpty)
    }
}
