import XCTest
#if canImport(NewsUI)
@testable import NewsUI
#endif

final class NewsFeedAccessCoordinatorTests: XCTestCase {
    private var started = 0
    private var forYouRetries = 0
    private var addedRetries = 0

    private func makeCoordinator() -> NewsFeedAccessCoordinator {
        return NewsFeedAccessCoordinator(effects: NewsFeedAccessEffects(startFeeds: { [unowned self] in
            self.started += 1
        }, retryForYou: { [unowned self] in
            self.forYouRetries += 1
        }, retryAdded: { [unowned self] in
            self.addedRetries += 1
        }))
    }

    private func assertEffects(started: Int, forYou: Int, added: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(self.started, started, "startFeeds", file: file, line: line)
        XCTAssertEqual(self.forYouRetries, forYou, "retryForYou", file: file, line: line)
        XCTAssertEqual(self.addedRetries, added, "retryAdded", file: file, line: line)
    }

    func testNoAccessDoesNothing() {
        let coordinator = makeCoordinator()
        coordinator.update(false, forYouFailed: true, addedFailed: true)
        coordinator.preload(fallback: { true })
        coordinator.update(false, forYouFailed: true, addedFailed: true)
        assertEffects(started: 0, forYou: 0, added: 0)
    }

    func testThePreloadStartsTheFeedsOnce() {
        let coordinator = makeCoordinator()
        coordinator.update(true, forYouFailed: false, addedFailed: false)
        assertEffects(started: 0, forYou: 0, added: 0)
        coordinator.preload(fallback: { false })
        assertEffects(started: 1, forYou: 0, added: 0)
        coordinator.preload(fallback: { true })
        coordinator.update(true, forYouFailed: true, addedFailed: true)
        assertEffects(started: 1, forYou: 0, added: 0)
    }

    func testAGrantAfterThePreloadStartsTheFeedsOnce() {
        let coordinator = makeCoordinator()
        coordinator.preload(fallback: { false })
        assertEffects(started: 0, forYou: 0, added: 0)
        coordinator.update(true, forYouFailed: false, addedFailed: false)
        coordinator.update(true, forYouFailed: false, addedFailed: false)
        assertEffects(started: 1, forYou: 0, added: 0)
    }

    func testARegainRetriesOnlyTheFailedFeeds() {
        let coordinator = makeCoordinator()
        coordinator.preload(fallback: { true })
        coordinator.update(false, forYouFailed: false, addedFailed: false)
        coordinator.update(true, forYouFailed: true, addedFailed: false)
        assertEffects(started: 1, forYou: 1, added: 0)
        coordinator.update(false, forYouFailed: false, addedFailed: true)
        coordinator.update(true, forYouFailed: false, addedFailed: true)
        assertEffects(started: 1, forYou: 1, added: 1)
        coordinator.update(false, forYouFailed: true, addedFailed: true)
        coordinator.update(true, forYouFailed: true, addedFailed: true)
        assertEffects(started: 1, forYou: 2, added: 2)
        coordinator.update(false, forYouFailed: false, addedFailed: false)
        coordinator.update(true, forYouFailed: false, addedFailed: false)
        assertEffects(started: 1, forYou: 2, added: 2)
    }
}
