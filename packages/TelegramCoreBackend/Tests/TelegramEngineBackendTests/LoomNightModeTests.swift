import FoundationUtils
import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import ThemeSettings
import XCTest
@testable import TelegramEngineBackend

final class LoomNightModeTests: XCTestCase {
    private final class Location: PlatformLocation {
        var answers: [(Result<PlatformLocationFix, PlatformLocationError>) -> Void] = [], cancelled = 0
        func requestFix(accuracy: PlatformLocationAccuracy, completion: @escaping (Result<PlatformLocationFix, PlatformLocationError>) -> Void) -> PlatformObservation {
            answers.append(completion)
            return PlatformBlockObservation { self.cancelled += 1 }
        }
    }

    private final class Names: PlatformGeocoder {
        func place(at coordinate: PlatformCoordinate, completion: @escaping (PlatformPlace?) -> Void) -> PlatformObservation {
            completion(coordinate.latitude > 60 ? nil : PlatformPlace(street: nil, city: "Lisbon", country: nil, countryCode: nil, state: nil))
            return PlatformBlockObservation {}
        }
        func coordinate(of address: String, completion: @escaping (PlatformCoordinate?) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    private static let environment: Logger = {
        let logger = Logger(rootPath: "", basePath: "")
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
        return logger
    }()

    private let platform = Platform.current, location = Location()
    private let lisbon = PlatformLocationFix(latitude: 38.72, longitude: -9.14, accuracy: 100, date: Date())!
    private let north = PlatformLocationFix(latitude: 69.65, longitude: 18.96, accuracy: 100, date: Date())!
    private var answers: [String] = []
    private lazy var manager: AccountManager<TelegramAccountManagerTypes> = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        _ = Self.environment
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: folder.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        addTeardownBlock {
            let opened = XCTestExpectation(description: "Account manager opened")
            let request = combineLatest(manager.transaction { _ in () }, manager.mediaBox.storageBox.all(), manager.mediaBox.cacheStorageBox.all()).start(completed: { opened.fulfill() })
            XCTAssertEqual(XCTWaiter.wait(for: [opened], timeout: 10), .completed)
            request.dispose()
            try? FileManager.default.removeItem(at: folder)
        }
        return manager
    }()
    private lazy var night = LoomAppDataNight(manager)

    override func setUp() { Platform.install(Platform.headless(location: location, geocoder: Names())) }
    override func tearDown() { Platform.install(platform) }

    private func locate(_ name: String) -> LoomCallToken {
        let token = LoomCallToken { [unowned self] result in
            switch result {
            case .success: answers.append(name + " done")
            case let .failure(error): answers.append(name + " " + (error.value.asString ?? ""))
            }
        }
        night.locate(LoomCall(token: token) { _, _ in })
        return token
    }

    private func settings() -> AutoNightThemePreferences {
        let read = expectation(description: "The settings")
        var settings = AutoNightThemePreferences.defaultSettings
        let request = (autoNightSettings(accountManager: manager) |> take(1) |> deliverOnMainQueue).start(next: { settings = $0 }, completed: { read.fulfill() })
        wait(for: [read], timeout: 10)
        request.dispose()
        return settings
    }

    private func settle() {
        let turn = expectation(description: "The answers")
        DispatchQueue.main.async { DispatchQueue.main.async { turn.fulfill() } }
        wait(for: [turn], timeout: 10)
    }

    func testTheSunIsFollowedAtThePlaceOfTheComputer() {
        night.setMode("sunrise")
        XCTAssertEqual(settings().schedule, .sunrise(latitude: 0, longitude: 0, localizedGeo: nil))
        _ = locate("page")
        location.answers[0](.success(lisbon))
        settle()
        XCTAssertEqual(answers, ["page done"])
        XCTAssertEqual(settings().schedule, .sunrise(latitude: 38.72, longitude: -9.14, localizedGeo: "Lisbon"))
        _ = locate("again")
        location.answers[1](.success(north))
        settle()
        XCTAssertEqual(settings().schedule, .sunrise(latitude: 69.65, longitude: 18.96, localizedGeo: nil))
    }

    func testThePageGetsTheTimesOfTheSun() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Europe/Lisbon")), noon = Date(timeIntervalSince1970: 1_798_200_000)
        let theme = AutoNightThemePreferences.defaultSettings.theme
        let schedule = AutoNightSchedule.sunrise(latitude: 38.72, longitude: -9.14, localizedGeo: "Lisbon")
        let sun = try XCTUnwrap(SunTimes(date: noon, timeZone: zone, latitude: 38.72, longitude: -9.14))
        XCTAssertEqual(LoomAppDataNight.record(AutoNightThemePreferences(schedule: schedule, theme: theme, systemBased: false), at: noon, timeZone: zone), [
            "ready": true, "system": false, "schedule": ["kind": "sunrise", "latitude": .double(38.72), "longitude": .double(-9.14), "geo": "Lisbon"],
            "sun": ["sunset": .int(Int(sun.sunset.timeIntervalSince1970)), "sunrise": .int(Int(sun.sunrise.timeIntervalSince1970))],
        ])
        XCTAssertEqual(LoomAppDataNight.record(AutoNightThemePreferences(schedule: .timeSensitive(from: 22, to: 9), theme: theme, systemBased: false)),
                       ["ready": true, "system": false, "schedule": ["kind": "hours", "from": 22, "to": 9], "sun": .null])
        XCTAssertEqual(LoomAppDataNight.record(AutoNightThemePreferences(schedule: nil, theme: theme, systemBased: true)), ["ready": true, "system": true, "schedule": .null, "sun": .null])
    }

    func testAnotherChoiceEndsTheSearchForThePlace() {
        let choices: [() -> Void] = [{ self.night.setHours(22, 9) }, { self.night.setMode("disabled") }, { self.night.setMode("system") }]
        for (index, choose) in choices.enumerated() {
            night.setMode("sunrise")
            _ = locate("search \(index)")
            choose()
            XCTAssertEqual(location.cancelled, index + 1)
            XCTAssertEqual(answers.last, "search \(index) cancelled")
            let chosen = settings()
            location.answers[index](.success(lisbon))
            settle()
            XCTAssertEqual(settings(), chosen)
        }
        XCTAssertNil(settings().schedule)
        XCTAssertEqual(answers.count, 3)
    }

    func testALateAnswerLeavesAModeThatWasChosenElsewhere() {
        night.setMode("sunrise")
        _ = locate("page")
        _ = updateAutoNightSettingsInteractively(accountManager: manager) { $0.withUpdatedSchedule(.timeSensitive(from: 21, to: 7)) }.start()
        location.answers[0](.success(lisbon))
        settle()
        XCTAssertEqual(settings().schedule, .timeSensitive(from: 21, to: 7))
    }

    func testTheSearchGoesOnWithoutThePage() {
        night.setMode("sunrise")
        locate("page").cancel()
        XCTAssertEqual(location.cancelled, 0)
        location.answers[0](.success(lisbon))
        settle()
        XCTAssertEqual(settings().schedule, .sunrise(latitude: 38.72, longitude: -9.14, localizedGeo: "Lisbon"))
        XCTAssertEqual(answers, [])
    }

    func testWithoutAPlaceThePageSaysSoAndKeepsTheLastOne() {
        night.setMode("sunrise")
        _ = locate("first")
        location.answers[0](.success(lisbon))
        settle()
        _ = locate("second")
        _ = locate("third")
        location.answers[2](.failure(.denied))
        settle()
        XCTAssertEqual(answers, ["first done", "second cancelled", "third failed"])
        XCTAssertEqual(settings().schedule, .sunrise(latitude: 38.72, longitude: -9.14, localizedGeo: "Lisbon"))
    }
}
