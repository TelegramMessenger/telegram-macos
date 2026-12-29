import Foundation
import XCTest
import InputDataUI
import LoomCompiler
import LoomCore
import LoomTools
@_spi(LoomDiagnostics) import LoomUI

final class LoomScreenScrollEndTests: XCTestCase {
    private func asked(initialPages: String = "[1]", rowsPerPage: Int, height: CGFloat) throws -> Value? {
        UITestBootstrap.install()
        LoomCompilation.useInProcessCompiler()
        let source = """
        state pages = \(initialPages)
        on scrollEnd() { if count(pages) < 8 { pages = pages + [count(pages) + 1] } }
        ScrollPage { VStack(spacing: 0) { for page in pages key page { Spacer().frame(width: 300, height: \(rowsPerPage * 46)) } } }
        """
        let screen = try LoomScreenController(.source(source), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 400, height: height))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        return try XCTUnwrap(screen.loomView).runtime.value(of: "pages")
    }

    func testAListThatDoesNotFillTheWindowAsksUntilItDoes() throws {
        XCTAssertEqual(try asked(rowsPerPage: 16, height: 2200), .list([.int(1), .int(2), .int(3)]))
    }

    func testAListLongerThanTheWindowWaitsForTheScroll() throws {
        XCTAssertEqual(try asked(rowsPerPage: 32, height: 900), .list([.int(1)]))
    }

    func testAnEmptyListDoesNotAskForMorePages() throws {
        XCTAssertEqual(try asked(initialPages: "[]", rowsPerPage: 16, height: 2200), .list([]))
    }
}
