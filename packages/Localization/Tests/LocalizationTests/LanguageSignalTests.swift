import XCTest
@testable import Localization

final class LanguageSignalTests: XCTestCase {
    private final class Observer {
        var deliveries = 0
    }

    private func apply(_ title: String) {
        applyUILocalization(.init(primaryComponent: .init(
            languageCode: "fr", localizedName: "French",
            localization: .init(version: 1, entries: [.string(key: "Test.Title", value: title)]),
            customPluralizationCode: nil
        ), secondaryComponent: nil))
    }

    func testPreparedLanguageWaitsForPublicationAndReusesBothTables() {
        defer { resetLanguage() }
        apply("Avant")
        weak var original: TelegramLocalization?
        original = appCurrentLanguage
        let items = "Test.Items"
        let subtitle = "Test.Subtitle"
        var titles: [String] = []
        let subscription = languageSignal.start(next: { snapshot in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertTrue(snapshot === appCurrentLanguage)
            titles.append(snapshot.primaryLanguage.table["Test.Title"] ?? "")
        })
        defer { subscription.dispose() }
        let published = expectation(description: "Prepared language published")
        DispatchQueue.global().async {
            let prepared = PreparedUILocalization(.init(primaryComponent: .init(
                languageCode: "custom", localizedName: "Test",
                localization: .init(version: 2, entries: [
                    .string(key: "Test.Title", value: "Après"),
                    .pluralizedString(key: items, zero: nil, one: nil, two: nil, few: "%d objets", many: nil, other: "%d items")
                ]), customPluralizationCode: "ru"
            ), secondaryComponent: .init(
                languageCode: "en", localizedName: "English",
                localization: .init(version: 1, entries: [.string(key: subtitle, value: "Fallback")]),
                customPluralizationCode: nil
            )))
            let primary = prepared.primaryLanguage.table
            let secondary = prepared.secondaryLanguage?.table
            DispatchQueue.main.async {
                XCTAssertTrue(appCurrentLanguage === original)
                XCTAssertEqual(titles, ["Avant"])
                prepared.apply()
                XCTAssertEqual(titles, ["Avant", "Après"])
                XCTAssertNil(original)
                XCTAssertTrue(appCurrentLanguage.primaryLanguage.table === primary)
                XCTAssertTrue(appCurrentLanguage.secondaryLanguage?.table === secondary)
                XCTAssertEqual(appCurrentLanguage.localizedName, "Test")
                XCTAssertEqual(translate(key: items + "_other", [2]), "2 objets")
                XCTAssertEqual(translate(key: subtitle, []), "Fallback")
                published.fulfill()
            }
        }
        wait(for: [published], timeout: 5)
    }

    func testReadersSeeAWholeLanguageWhileItIsReplaced() {
        defer { resetLanguage() }
        apply("0")
        weak var original: TelegramLocalization?
        original = appCurrentLanguage
        DispatchQueue.concurrentPerform(iterations: 8) { worker in
            for step in 0 ..< 500 {
                if worker < 2 {
                    apply("\(worker * 500 + step)")
                } else {
                    let language = appCurrentLanguage
                    XCTAssertEqual(language.languageCode, "fr")
                    XCTAssertNotNil(language.primaryLanguage.table["Test.Title"].flatMap { Int($0) })
                }
            }
        }
        XCTAssertNil(original)
        apply("last")
        let key = "Test.Title"
        XCTAssertEqual(translate(key: key, []), "last")
    }

    func testExpandedPluralTablesMatchFlatStorageAndReleaseOnReplacement() {
        defer { resetLanguage() }
        let forms = ["zero", "one", "two", "few", "many", "other"]
        let keys = (0 ..< 600).map { "Count.\($0)" }
        let labels = (0 ..< 12000).map { "Title.\($0)" }
        let flatForms = keys.flatMap { key in forms.map { (key + "_" + $0, $0) } }
        func install(grouped: Bool) {
            applyUILocalization(.init(primaryComponent: .init(
                languageCode: "cy", localizedName: "Welsh",
                localization: .init(version: 1, entries: labels.map { .string(key: $0, value: "Title") } + (
                    grouped
                        ? keys.map { .pluralizedString(key: $0, zero: "zero", one: "one", two: "two", few: "few", many: "many", other: "other") }
                        : flatForms.map { .string(key: $0.0, value: $0.1) }
                )),
                customPluralizationCode: nil
            ), secondaryComponent: nil))
        }
        autoreleasepool { install(grouped: true) }
        autoreleasepool { install(grouped: false) }
        weak var previous = appCurrentLanguage.primaryLanguage.table
        withHeapGrowth(bytes: 64 * 1024) {
            autoreleasepool { install(grouped: true) }
        }
        XCTAssertNil(previous)
        let table = appCurrentLanguage.primaryLanguage.table
        XCTAssertEqual(table.count, labels.count + keys.count * forms.count)
        XCTAssertEqual(table[labels.last!], "Title")
        for key in keys {
            for form in forms {
                XCTAssertEqual(table[key + "_" + form], form)
            }
        }
    }

    private func resetLanguage() {
        applyUILocalization(.init(primaryComponent: .init(
            languageCode: "en", localizedName: "English",
            localization: .init(version: 0, entries: []), customPluralizationCode: nil
        ), secondaryComponent: nil))
    }

    func testConcurrentReadsShareOneSnapshotUntilTheLanguageChanges() {
        defer { resetLanguage() }
        let key = "Test.Title"
        apply("Un")
        weak var previous: TelegramLocalization?
        autoreleasepool {
            let snapshot = appCurrentLanguage
            previous = snapshot
            DispatchQueue.concurrentPerform(iterations: 128) { _ in
                XCTAssertTrue(appCurrentLanguage === snapshot)
                XCTAssertEqual(translate(key: key, []), "Un")
            }
            apply("Deux")
            XCTAssertFalse(appCurrentLanguage === snapshot)
            XCTAssertEqual(translate(key: key, []), "Deux")
            XCTAssertEqual(translate(key: key, hash: nil, [], language: snapshot), "Un")
        }
        XCTAssertNil(previous)
    }

    func testObserversReceiveCurrentSnapshotAndEveryRevisionUntilDisposed() {
        defer { resetLanguage() }
        let signal = languageSignal
        apply("Un")
        weak var first = appCurrentLanguage
        var titles: [String] = []
        let subscription = signal.start(next: { snapshot in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertTrue(snapshot === appCurrentLanguage)
            titles.append(snapshot.primaryLanguage.table["Test.Title"] ?? "")
        })
        XCTAssertEqual(titles, ["Un"])
        apply("Deux")
        XCTAssertNil(first)
        apply("Deux")
        XCTAssertEqual(titles, ["Un", "Deux", "Deux"])
        var replay: [String] = []
        let other = signal.start(next: { snapshot in replay.append(snapshot.primaryLanguage.table["Test.Title"] ?? "") })
        subscription.dispose()
        apply("Trois")
        other.dispose()
        XCTAssertEqual(titles, ["Un", "Deux", "Deux"])
        XCTAssertEqual(replay, ["Deux", "Trois"])
    }

    func testAChangeOfTheFormatsPublishesTheSameTextsAgain() {
        defer { resetLanguage() }
        apply("Un")
        let drained = expectation(description: "language published")
        var seen: [TelegramLocalization] = []
        let subscription = languageSignal.start(next: { seen.append($0) })
        defer { subscription.dispose() }
        NotificationCenter.default.post(name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(seen.map(\.localizedName), ["French", "French"])
        XCTAssertFalse(seen.first === seen.last)
        XCTAssertTrue(seen.first?.primaryLanguage === seen.last?.primaryLanguage)
        XCTAssertTrue(seen.last === appCurrentLanguage)
    }

    func testNestedLanguageChangeDoesNotRestoreAnEarlierTranslation() {
        defer { resetLanguage() }
        apply("Un")
        let first = languageSignal.start(next: { snapshot in
            if snapshot.primaryLanguage.table["Test.Title"] == "Deux" {
                self.apply("Trois")
            }
        })
        defer { first.dispose() }
        var titles: [String] = []
        let second = languageSignal.start(next: { snapshot in
            titles.append(snapshot.primaryLanguage.table["Test.Title"] ?? "")
        })
        defer { second.dispose() }
        apply("Deux")
        XCTAssertEqual(titles, ["Un", "Trois"])
        XCTAssertEqual(titles.last, appCurrentLanguage.primaryLanguage.table["Test.Title"])
    }

    func testMainLanguageChangeOvertakesQueuedDeliveryWithoutLosingLaterChanges() {
        defer { resetLanguage() }
        apply("Un")
        let drained = expectation(description: "language changes delivered")
        var titles: [String] = []
        let subscription = languageSignal.start(next: { snapshot in
            XCTAssertTrue(Thread.isMainThread)
            titles.append(snapshot.primaryLanguage.table["Test.Title"] ?? "")
        })
        defer { subscription.dispose() }
        let sent = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            self.apply("Deux")
            sent.signal()
        }
        XCTAssertEqual(sent.wait(timeout: .now() + 5), .success)
        apply("Trois")
        DispatchQueue.global().async {
            self.apply("Quatre")
            self.apply("Cinq")
            DispatchQueue.main.async { drained.fulfill() }
        }
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(titles, ["Un", "Trois", "Quatre", "Cinq"])
    }

    func testLanguageObserversShareTheMainQueueDelivery() {
        let signal = languageSignal
        signal.start(next: { _ in }).dispose()
        let count = 200
        let observers = withHeapGrowth(blocks: count * 6) {
            (0..<count).map { _ in signal.start(next: { _ in }) }
        }
        observers.forEach { $0.dispose() }
    }

    func testBackgroundReplayCannotUndoANewerMainThreadChange() {
        defer { resetLanguage() }
        apply("Un")
        let started = DispatchSemaphore(value: 0)
        let disposed = expectation(description: "replay drained")
        let observer = Observer()
        DispatchQueue.global().async {
            let subscription = languageSignal.start(next: { snapshot in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(snapshot.primaryLanguage.table["Test.Title"], "Deux")
                observer.deliveries += 1
            })
            DispatchQueue.main.async {
                subscription.dispose()
                disposed.fulfill()
            }
            started.signal()
        }
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        apply("Deux")
        wait(for: [disposed], timeout: 5)
        XCTAssertEqual(observer.deliveries, 1)
    }

    func testDisposalReleasesObserverBeforeQueuedChangesDrain() {
        defer { resetLanguage() }
        let sent = DispatchSemaphore(value: 0)
        let drained = expectation(description: "delivery drained")
        weak var released: Observer?
        autoreleasepool {
            let observer = Observer()
            released = observer
            let subscription = languageSignal.start(next: { _ in observer.deliveries += 1 })
            DispatchQueue.global().async {
                self.apply("Deux")
                DispatchQueue.main.async { drained.fulfill() }
                sent.signal()
            }
            XCTAssertEqual(sent.wait(timeout: .now() + 5), .success)
            subscription.dispose()
            XCTAssertEqual(observer.deliveries, 1)
        }
        XCTAssertNil(released)
        wait(for: [drained], timeout: 5)
    }

    func testDisposingLanguageSubscriptionsReleasesObserversIndependently() {
        let signal = languageSignal
        weak var released: Observer?
        let remaining = Observer()
        let subscription = signal.start(next: { _ in remaining.deliveries += 1 })
        defer { subscription.dispose() }
        for _ in 0..<100 {
            autoreleasepool {
                let observer = Observer()
                released = observer
                let temporary = signal.start(next: { _ in observer.deliveries += 1 })
                XCTAssertEqual(observer.deliveries, 1)
                temporary.dispose()
            }
            XCTAssertNil(released)
        }
        XCTAssertEqual(remaining.deliveries, 1)
    }

    func testBackgroundSubscriptionReplaysOnMain() {
        let delivered = expectation(description: "Language replay")
        let disposed = expectation(description: "Disposed")
        DispatchQueue.global().async {
            let subscription = languageSignal.start(next: { snapshot in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertTrue(snapshot === appCurrentLanguage)
                delivered.fulfill()
            })
            DispatchQueue.main.async {
                subscription.dispose()
                disposed.fulfill()
            }
        }
        wait(for: [delivered, disposed], timeout: 5, enforceOrder: true)
    }
}
