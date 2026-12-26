import XCTest
@testable import HiddenSpace

let fastParameters = HiddenSpaceKDFParameters(memoryKiB: 64, iterations: 1, lanes: 1)

class HiddenSpaceTestCase: XCTestCase {
    private(set) var root: URL!
    var directoryPrefix: String { String(describing: type(of: self)) }

    override func setUpWithError() throws {
        let name = "\(self.directoryPrefix)-\(UUID().uuidString)"
        self.root = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: self.root)
    }

    func makeStore() throws -> HiddenSpaceStore {
        let store = HiddenSpaceStore(directory: self.root, parameters: fastParameters)
        try store.prepare()
        return store
    }
}

class PreparedHiddenSpaceTestCase: HiddenSpaceTestCase {
    private(set) var store: HiddenSpaceStore!

    override func setUpWithError() throws {
        try super.setUpWithError()
        self.store = try self.makeStore()
    }
}
