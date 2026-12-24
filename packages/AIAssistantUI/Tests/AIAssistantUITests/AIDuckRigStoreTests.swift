import Foundation
import XCTest
@testable import AIAssistantUI

final class AIDuckRigStoreTests: XCTestCase {
    private func fakeApp(newest: Int?, oldest: Int?, rig: Bool = true) throws -> URL {
        let app = URL(fileURLWithPath: "/tmp/dkr-app-\(UInt32.random(in: 0 ... UInt32.max)).app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Resources/Duck"), withIntermediateDirectories: true)
        if rig {
            try Data([1, 2, 3]).write(to: app.appendingPathComponent(AIDuckRigStore.rigPath))
        }
        var info: [String: Any] = [:]
        info[AIDuckRigStore.rendererKey] = newest
        info[AIDuckRigStore.oldestRendererKey] = oldest
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    func testDictatorMustSpeakTelegramsVersion() throws {
        let version = Int(DuckWire.version)
        let cases: [(Int?, Int?, Bool, Bool)] = [
            (version, nil, true, true),
            (version + 1, version, true, true),
            (version + 1, version + 1, true, false),
            (version - 1, nil, true, false),
            (nil, nil, true, false),
            (version, nil, false, false),
        ]
        for (newest, oldest, rig, expected) in cases {
            let app = try fakeApp(newest: newest, oldest: oldest, rig: rig)
            XCTAssertEqual(AIDuckRigStore.supportsRemote(app), expected, "\(String(describing: newest)) \(String(describing: oldest)) \(rig)")
            try? FileManager.default.removeItem(at: app)
        }
    }

    func testTheDuckFallsBackToTheBubbleWhenDictatorStopsDrawing() throws {
        let app = try fakeApp(newest: Int(DuckWire.version), oldest: nil)
        defer { try? FileManager.default.removeItem(at: app) }
        var prepared = false
        AIDuckRigStore.shared.prepare(app: app) {
            prepared = true
        }
        let deadline = Date().addingTimeInterval(3)
        while !prepared, Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertTrue(AIDuckRigStore.shared.isAvailable)
        XCTAssertFalse(AIDuckRigStore.shared.isDrawing)
        var changes = 0
        let observer = NotificationCenter.default.addObserver(forName: AIDuckRigStore.drawingChanged, object: nil, queue: nil) { _ in
            changes += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        AIDuckRigStore.shared.note(.drawing)
        XCTAssertTrue(AIDuckRigStore.shared.isDrawing)
        AIDuckRigStore.shared.note(.unavailable)
        XCTAssertTrue(AIDuckRigStore.shared.isDrawing)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: AIDuckRigStore.lostGrace / 2))
        AIDuckRigStore.shared.note(.drawing)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: AIDuckRigStore.lostGrace))
        XCTAssertTrue(AIDuckRigStore.shared.isDrawing)
        AIDuckRigStore.shared.note(.unavailable)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: AIDuckRigStore.lostGrace + 0.3))
        XCTAssertFalse(AIDuckRigStore.shared.isDrawing)
        XCTAssertEqual(changes, 2)
    }
}
