import XCTest
@testable import HarnessCore

final class ModelRouterTests: XCTestCase {
    private func router(onDevice: ((String, String, TimeInterval) -> Result<String, HarnessFailure>)?, supported: Bool = true, main: @escaping () -> Result<String, HarnessFailure> = { .success("Main title") }) -> SmallModelRouter {
        return SmallModelRouter(onDevice: onDevice, supportsLanguage: { _ in supported }, detectLanguage: OnDeviceAI.language, main: { _, _ in main() })
    }

    func testOnDeviceAnswerIsUsedWhenItIsGood() {
        let outcome = router(onDevice: { _, _, timeout in
            XCTAssertEqual(timeout, SmallModelRouter.onDeviceTimeout)
            return .success("Weekend trip to Paris")
        }).run(job: "chat title", system: "s", user: "u", input: "Plan a weekend trip to Paris for two people", accept: ClientServer.cleanTitle)
        XCTAssertEqual(outcome.route, .onDevice)
        XCTAssertEqual(try? outcome.result.get(), "Weekend trip to Paris")
    }

    func testFallsBackOnErrorTimeoutAndUnusableOutput() {
        for failure in [Result<String, HarnessFailure>.failure(HarnessFailure("timed out")), .success("   "), .success("Поездка в Париж на выходные")] {
            let outcome = router(onDevice: { _, _, _ in failure }).run(job: "chat title", system: "s", user: "u", input: "Plan a weekend trip to Paris for two people", accept: ClientServer.cleanTitle)
            XCTAssertEqual(outcome.route, .main)
            XCTAssertEqual(try? outcome.result.get(), "Main title")
        }
    }

    func testSkipsOnDeviceForUnsupportedLanguageOrWhenUnavailable() {
        var called = false
        let unsupported = router(onDevice: { _, _, _ in
            called = true
            return .success("x")
        }, supported: false).run(job: "chat title", system: "s", user: "u", input: "Нарисуй красивую машину на закате", accept: ClientServer.cleanTitle)
        XCTAssertFalse(called)
        XCTAssertEqual(unsupported.route, .main)
        XCTAssertEqual(router(onDevice: nil).run(job: "chat title", system: "s", user: "u", input: "hello there friend", accept: ClientServer.cleanTitle).route, .main)
    }

    func testMainModelGarbageIsAnError() {
        let outcome = router(onDevice: nil, main: { .success("") }).run(job: "chat title", system: "s", user: "u", input: "hello", accept: ClientServer.cleanTitle)
        XCTAssertThrowsError(try outcome.result.get())
    }
}
