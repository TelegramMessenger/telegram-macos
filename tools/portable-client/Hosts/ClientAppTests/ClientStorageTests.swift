@testable import ClientApp
import Foundation
import LoomCore
import XCTest

final class ClientStorageTests: XCTestCase {
    private func files(_ folder: String) throws -> [String: Int] {
        let base = URL(fileURLWithPath: folder)
        return try FileManager.default.subpathsOfDirectory(atPath: folder).filter { !$0.contains("storage") }.reduce(into: [:]) { files, path in
            let values = try? base.appendingPathComponent(path).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            if values?.isRegularFile == true { files[path] = values?.fileSize }
        }
    }

    func testClearingTheCacheFreesWhatThePageReports() throws {
        let sample = try SampleApp(self), folder = sample.account.postbox.mediaBox.basePath
        try sample.open("data", "Data and Storage")
        try sample.settle("settings") { sample.shows("storage") }
        try sample.open("storage", "Storage Usage")
        let page = try XCTUnwrap(sample.page)
        func data(_ name: String) -> Value { page.value("data").fields?[name] ?? .null }
        try sample.settle("totals") { data("hasStats") == true && (data("total").asInt ?? 0) > 0 }
        let total = try XCTUnwrap(data("total").asInt), categories = data("categories").asList ?? []
        XCTAssertEqual(categories.compactMap { $0.fields?["bytes"]?.asInt }.reduce(0, +), total)
        XCTAssertGreaterThan(categories.count, 1)
        let before = try files(folder)

        try sample.tap("clear")
        try sample.settle("question") { !sample.dialog.isEmpty }
        _ = sample.app.window?.emitted?("answered", ["ok"])
        try sample.settle("empty cache") { data("cleared") == true }
        try sample.settle("freed space") {
            let left = (try? files(folder)) ?? before
            return before.filter { left[$0.key] == nil }.values.reduce(0, +) == total
        }
    }
}
