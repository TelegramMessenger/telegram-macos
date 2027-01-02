import XCTest
@testable import TelegramEngineBackend

final class StatisticsChartColumnsTests: XCTestCase {
    private func json(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    func testSeriesFollowTheColumnsAndKeepTheirLoomRecordShape() throws {
        let data = try StatisticsChartColumns.data(json([
            "columns": [["b", 7, "8.5"], ["t", 1700000000000, "1700000060000"], ["a", -4, 0]],
            "types": ["a": "bar", "b": "area", "t": "x"],
            "names": ["a": "Views", "b": "Подписки"],
            "colors": ["a": "orange#000000", "b": "#00aBbC80"],
        ]))
        XCTAssertEqual(data.x, [.double(1700000000), .double(1700000060)])
        XCTAssertEqual(data.series, [
            .record(["id": "y0", "name": "Подписки", "color": "#00ABBC", "values": .list([.double(7), .double(8.5)])]),
            .record(["id": "y1", "name": "Views", "color": "#FF9500", "values": .list([.double(-4), .double(0)])]),
        ])
    }

    func testFractionalValuesOfAParsedGraphAreDrawn() throws {
        let json = """
        {"columns": [["x", 0, 23], ["a", 0.1, 1234567.89]], "types": {"x": "x", "a": "line"}, "names": {"a": "Views"}, "colors": {"a": "#112233"}}
        """
        let series = try StatisticsChartColumns.data(json).series
        XCTAssertEqual(series, [.record(["id": "y0", "name": "Views", "color": "#112233", "values": .list([.double(0.1), .double(1234567.89)])])])
    }

    func testUnusableChartThrowsCorruptFile() {
        let missingColors = """
        {"columns": [["x", 0, 23], ["a", 10, 20]], "types": {"x": "x", "a": "line"}, "names": {"a": "Views"}}
        """
        for input in ["", missingColors] {
            XCTAssertThrowsError(try StatisticsChartColumns.data(input)) { error in
                XCTAssertEqual((error as? CocoaError)?.code, .fileReadCorruptFile)
            }
        }
    }
}
