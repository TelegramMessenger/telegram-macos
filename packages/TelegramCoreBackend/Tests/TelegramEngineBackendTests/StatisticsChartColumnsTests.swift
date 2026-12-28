import Foundation
import LoomCore
import XCTest
@testable import TelegramEngineBackend

final class StatisticsChartColumnsTests: XCTestCase {
    private func json(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private func graph(_ color: String = "#112233") -> [String: Any] {
        [
            "columns": [["x", 0, 23], ["a", 10, 20]],
            "types": ["x": "x", "a": "line"],
            "names": ["a": "Views"],
            "colors": ["a": color],
        ]
    }

    func testSeriesFollowTheColumnsAndKeepTheirLoomRecordShape() throws {
        let data = try StatisticsChartColumns.data(json([
            "columns": [["b", 7, "8.5"], ["t", 1700000000000, "1700000060000"], ["a", -4, 0]],
            "types": ["a": "bar", "b": "area", "t": "x"],
            "names": ["a": "Views", "b": "Подписки"],
            "colors": ["a": "orange#000000", "b": "#00aBbC80"],
        ]))
        XCTAssertEqual(data.x, [1700000000, 1700000060])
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

    func testHourlyAxisEndsAt23AndStepUsesMillisecondsAfterThat() throws {
        var input = graph()
        input["columns"] = [["x", 0, 23, 24, 1000], ["a", 1, 2, 3, 4]]
        input["types"] = ["x": "x", "a": "step"]
        let x = try StatisticsChartColumns.data(json(input)).x
        XCTAssertEqual(x, [0, 23, Date(timeIntervalSince1970: 0.024).timeIntervalSince1970, 1])
    }

    func testNamedColorsTakePriorityOverFallbacksAndHexDropsAlpha() throws {
        let cases = [
            "red": "#FF3B30", "green": "#34C759", "blue": "#007AFF", "golden": "#FFCC00",
            "yellow": "#FFCC00", "lightgreen": "#7ED321", "lightblue": "#5AC8FA", "seablue": "#35AFDC",
            "orange": "#FF9500", "violet": "#AF52DE", "emerald": "#50E3C2", "pink": "#FF2D55", "indigo": "#5E5CE6",
            "Red#abcdef": "#FF3B30", "unknown#abcDEF": "#ABCDEF", "abcdef00": "#ABCDEF", "#000001": "#000001",
        ]
        for (literal, expected) in cases {
            let series = try StatisticsChartColumns.data(json(graph(literal))).series
            guard case let .record(row)? = series.first else { return XCTFail(literal) }
            XCTAssertEqual(row["color"], .string(expected), literal)
        }
    }

    func testIncompleteSeriesAndInvalidValuesFailAsAUnit() throws {
        for key in ["columns", "types", "names", "colors"] {
            var input = graph()
            input[key] = nil
            let encoded = try json(input)
            XCTAssertThrowsError(try StatisticsChartColumns.data(encoded), key)
        }
        let invalid: [[[Any]]] = [[], [["x", 1]], [["a", 2]], [["x"], ["a"]], [["x", 1, 2], ["a", 3]],
                                  [["x", 1], ["z", 3]], [["x", 1], ["a", NSNull()]], [["x", "NaN"], ["a", 1]]]
        for columns in invalid {
            var input = graph()
            input["columns"] = columns
            let encoded = try json(input)
            XCTAssertThrowsError(try StatisticsChartColumns.data(encoded))
        }
        for color in ["", "#123", "#nothex", "unknown", "#00ABCCDD00"] {
            let encoded = try json(graph(color))
            XCTAssertThrowsError(try StatisticsChartColumns.data(encoded), color)
        }
    }
}
