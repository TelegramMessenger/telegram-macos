import Foundation
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramMediaImages

final class WebFileDataTests: XCTestCase {
    func testEveryValueComesOnceFromOneRequestAndAnEmptyPartIsDropped() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        try Data([1, 2, 3, 4]).write(to: URL(fileURLWithPath: path))
        defer { try? FileManager.default.removeItem(atPath: path) }
        func part(_ size: Int64, _ complete: Bool) -> EngineMediaResource.ResourceData {
            return EngineMediaResource.ResourceData(path: path, availableSize: size, isComplete: complete)
        }
        var requests = 0
        let data = Signal<EngineMediaResource.ResourceData, NoError> { subscriber in
            requests += 1
            [part(0, false), part(2, false), part(4, true)].forEach(subscriber.putNext)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        var values: [String] = []
        _ = chatMessageWebFilePhotoDatas(data).start(next: { value in
            values.append("\(value.fullSizeData?.count ?? -1) \(value.fullSizeComplete)")
        }, completed: {
            values.append("completed")
        })
        XCTAssertEqual(values, ["2 false", "4 true", "completed"])
        XCTAssertEqual(requests, 1)
    }
}
