@testable import AppWiring
import ChatListUI
import FeatureScreensUI
import Foundation
import Localization
import PlatformServices
import SwiftSignalKit
import TelegramCore
import XCTest

final class CrashReportWiringTests: WiringTestCase {
    private final class Icon: PlatformApplicationIcon {
        let size = CGSize(width: 512, height: 512)
        private(set) var asked: [CGSize] = []

        func bitmap(pixelSize: CGSize) -> PlatformImage? {
            asked.append(pixelSize)
            return nil
        }
    }

    private let suite = "crash-reports-" + UUID().uuidString
    private var reportsDirectory: URL!
    private var card: ChatListCrashReportCard?, shown: Disposable?, sentReports: [(files: [String], caption: String)] = []

    override func setUpWithError() throws { reportsDirectory = try folder() }

    override func tearDown() {
        shown?.dispose()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func program(_ name: String) throws -> CrashedProgram {
        let reports = CrashReportStore(handledKey: name, directory: reportsDirectory, executablePath: "/Programs/" + name, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)), now: Date(timeIntervalSince1970: 0))
        return CrashedProgram(reports: reports, title: { "\(name) stopped, \($0)" }, caption: { "\(name) \($0.appVersion)" })
    }

    private func crash(_ name: String, _ version: String, minute: Double) throws {
        let parts = [["bug_type": "309", "incident_id": name + version, "app_version": version, "build_version": "283"], ["procPath": "/Programs/" + name]]
        let file = reportsDirectory.appendingPathComponent("\(name)-\(version).ips")
        try Data(parts.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n").utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: minute * 60)], ofItemAtPath: file.path)
    }

    private func show(_ programs: [CrashedProgram]) {
        shown = crashReportCard(programs) { [unowned self] in sentReports.append(($0.map(\.url.lastPathComponent), $1)) }.start(next: { [unowned self] in card = $0 })
    }

    func testTheReportsOfTheFirstProgramAreSentTogetherAndTheNextProgramFollows() throws {
        try crash("Telegram", "1", minute: 1)
        try crash("Telegram", "2", minute: 2)
        try crash("Dictator", "3", minute: 3)
        show([try program("Telegram"), try program("Dictator")])
        waitUntil("The first program is shown", timeout: 30) { card?.title == "Telegram stopped, 2" }
        XCTAssertEqual(card?.id, "Telegram2")

        card?.action()
        XCTAssertEqual(sentReports.map(\.files), [["Telegram-2.ips", "Telegram-1.ips"]])
        XCTAssertEqual(sentReports.map(\.caption), ["Telegram 2"])
        waitUntil("The next program is shown", timeout: 30) { card?.title == "Dictator stopped, 1" }

        card?.dismiss()
        waitUntil("The card is dismissed", timeout: 30) { card == nil }
        XCTAssertEqual(sentReports.count, 1)
        XCTAssertEqual(try program("Telegram").reports.scan().count + program("Dictator").reports.scan().count, 0)
    }

    func testTheReportsWaitForTheChatList() {
        var asked = 0
        func others() -> [CrashedProgram] {
            asked += 1
            return []
        }
        AppHooks.installCrashReportCard(channel: "portable", others: others())
        XCTAssertEqual(asked, 0)
    }

    func testTheCardOfTheAppHasItsTextsAndItsIcon() throws {
        let texts = ["Caption": "Crash of %1$@ (%2$@, %3$@)", "CardInfo": "Send it", "CardTitle": "It quit", "CardTitleTimes_other": "It quit %1$d times"].map { LocalizationEntry.string(key: "CrashReport." + $0.key, value: $0.value) }
        applyUILocalization(LocalizationSettings(primaryComponent: LocalizationComponent(languageCode: "en", localizedName: "English", localization: TelegramCore.Localization(version: 0, entries: texts), customPluralizationCode: nil), secondaryComponent: nil))
        let usual = Platform.current.application.icon, icon = Icon()
        Platform.current.application.icon = icon
        defer { Platform.current.application.icon = usual }

        let app = CrashedProgram.app(channel: "portable")
        XCTAssertEqual([1, 3].map(app.title), ["It quit", "It quit 3 times"])
        try crash("Telegram", "12.4", minute: 1)
        XCTAssertEqual(try program("Telegram").reports.scan().map(app.caption), ["Crash of 12.4 (283, portable)"])

        show([try program("Telegram")])
        waitUntil("The application crash card opens", timeout: 30) { card != nil }
        XCTAssertEqual(card?.info, "Send it")
        XCTAssertEqual(icon.asked, [CGSize(width: 60, height: 60)])
    }
}
