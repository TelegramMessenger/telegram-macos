#if DEBUG
import XCTest
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class MockupsTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    private var directory: URL!

    override func setUpWithError() throws {
        LoomCompilation.useInProcessCompiler()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("mockups-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ name: String, _ text: String) throws {
        try text.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private static let page = """
    title "Page"
    import mock
    state count = 0
    Screen { Text("Count").id("count"); Text(mock.state("label")).id("label") }
    """

    func testDiscoveryListsValidLoomFilesWithTheirData() throws {
        try write("b.loom", Self.page)
        try write("a.loom", Self.page)
        try write("a.json", "{\"count\": 3}")
        try write("README.md", "")
        try write("bad name.loom", Self.page)
        try write("notes.txt", "")
        let folder = LoomMockupFolder(directory: directory)
        XCTAssertEqual(folder.list().map(\.name), ["a", "b"])
        XCTAssertNotNil(folder.list()[0].data)
        XCTAssertNil(folder.list()[1].data)
        XCTAssertNil(folder.mockup(named: "../a"))
        XCTAssertNil(folder.mockup(named: "missing"))
        XCTAssertFalse(LoomMockupFolder.isValidName(".hidden"))
        XCTAssertFalse(LoomMockupFolder.isValidName("a/b"))
        XCTAssertEqual(LoomMockupFolder(checkout: URL(fileURLWithPath: "/repo")).directory.path, "/repo/mockups")
    }

    func testStateReadsTheJsonObject() throws {
        try write("a.loom", Self.page)
        try write("a.json", "{\"count\": 3, \"label\": \"Hi\", \"items\": [{\"id\": \"1\"}]}")
        let folder = LoomMockupFolder(directory: directory)
        let state = try folder.state("a")
        XCTAssertEqual(state["count"], .int(3))
        XCTAssertEqual(state["label"], .string("Hi"))
        XCTAssertEqual(state["items"]?.asList?.count, 1)
        try write("b.loom", Self.page)
        XCTAssertEqual(try folder.state("b"), [:])
        try write("b.json", "[1, 2]")
        XCTAssertThrowsError(try folder.state("b"))
        XCTAssertThrowsError(try folder.state("missing"))
    }

    func testCompileUsesThePreludeAndTheMockLibrary() throws {
        try write("a.loom", Self.page)
        let folder = LoomMockupFolder(directory: directory)
        let document = try folder.compile("a", prelude: LoomPrelude.telegram)
        XCTAssertTrue(document.functions.contains("mock.state"))
        try write("broken.loom", "Screen { Text( }")
        XCTAssertThrowsError(try folder.compile("broken", prelude: LoomPrelude.telegram))
    }

    func testCheckoutExamplesCompile() throws {
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = LoomMockupFolder(checkout: checkout)
        let names = folder.list().map(\.name)
        XCTAssertTrue(names.contains("example"))
        XCTAssertTrue(names.contains("example-modal"))
        for name in ["example", "example-modal"] {
            let document = try folder.compile(name, prelude: LoomPrelude.telegram)
            XCTAssertFalse(try folder.state(name).isEmpty && name == "example", name)
            XCTAssertEqual(LoomMockupPresentation.resolve(flag: nil, meta: document.meta), name == "example" ? .page : .modal)
        }
    }

    func testWatchReportsChangedMockupsAndRecompiles() throws {
        try write("a.loom", Self.page)
        try write("b.loom", Self.page)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -5)], ofItemAtPath: directory.appendingPathComponent("a.loom").path)
        let folder = LoomMockupFolder(directory: directory)
        let first = try folder.compile("a", prelude: LoomPrelude.telegram)
        let changed = expectation(description: "changed")
        var reported: Set<String> = []
        let watch = folder.watch(interval: .milliseconds(20)) { names in
            reported.formUnion(names)
            changed.fulfill()
        }
        try write("a.loom", Self.page.replacingOccurrences(of: "Count", with: "Total"))
        wait(for: [changed], timeout: 5)
        withExtendedLifetime(watch) {}
        XCTAssertEqual(reported, ["a"])
        let second = try folder.compile("a", prelude: LoomPrelude.telegram)
        XCTAssertNotEqual(first, second)
    }

    func testChangedNames() {
        let t0 = Date(timeIntervalSince1970: 0), t1 = Date(timeIntervalSince1970: 1)
        XCTAssertEqual(LoomMockupFolder.changedNames(from: ["a.loom": t0, "b.loom": t0], to: ["a.loom": t1, "b.loom": t0]), ["a"])
        XCTAssertEqual(LoomMockupFolder.changedNames(from: ["a.loom": t0, "a.json": t0], to: ["a.loom": t0, "a.json": t1]), ["a"])
        XCTAssertEqual(LoomMockupFolder.changedNames(from: ["a.loom": t0, "b.loom": t0], to: ["a.loom": t0, "b.loom": t0, "logo.png": t1]), ["a", "b"])
        XCTAssertEqual(LoomMockupFolder.changedNames(from: ["a.loom": t0], to: [:]), ["a"])
        XCTAssertEqual(LoomMockupFolder.changedNames(from: ["a.loom": t0], to: ["a.loom": t0]), [])
    }

    func testMockLibraryServesFakeDataAndHarmlessActions() throws {
        try write("a.loom", """
        import mock
        on go() { mock.toast("hi"); mock.log("x"); mock.close() }
        Screen { Text(mock.state("label")) }
        """)
        let document = try LoomMockupFolder(directory: directory).compile("a", prelude: LoomPrelude.telegram)
        var toasts: [String] = [], logs: [String] = [], closed = 0
        let libraries = LoomMockupLibrary.make(state: ["label": .string("Hi")], toast: { toasts.append($0) }, log: { logs.append($0) }, close: { closed += 1 })
        XCTAssertTrue(libraries.unimplemented.isEmpty)
        XCTAssertEqual(libraries.callPure("mock.state", [.string("label")]), .string("Hi"))
        XCTAssertEqual(libraries.callPure("mock.state", [.string("missing")]), .null)
        let resolved = libraries.resolve(document, trust: .user)
        for (index, name) in document.functions.enumerated() where name == "mock.toast" || name == "mock.log" || name == "mock.close" {
            let action = try XCTUnwrap(resolved.actions[index], name)
            action(name == "mock.close" ? [] : [.string(name == "mock.toast" ? "hi" : "x")], LoomCall(send: { _, _ in }))
        }
        XCTAssertEqual(toasts, ["hi"])
        XCTAssertEqual(logs, ["x"])
        XCTAssertEqual(closed, 1)
    }

    func testMockupsCannotCallAppLibrariesAtTheirTrust() {
        let registry = LoomMockupLibrary.registry()
        XCTAssertEqual(registry.function("mock.toast")?.access, .public)
        XCTAssertEqual(registry.function("developer.loomDeveloper")?.access, .app)
        XCTAssertFalse(LoomTrust.user.allows(.app))
    }

    func testPresentationRouting() {
        XCTAssertEqual(LoomMockupPresentation.resolve(flag: nil, meta: LoomRecord()), .page)
        XCTAssertEqual(LoomMockupPresentation.resolve(flag: nil, meta: LoomRecord(["presentation": .string("modal")])), .modal)
        XCTAssertEqual(LoomMockupPresentation.resolve(flag: nil, meta: LoomRecord(["presentation": .string("push")])), .page)
        XCTAssertEqual(LoomMockupPresentation.resolve(flag: "page", meta: LoomRecord(["presentation": .string("modal")])), .page)
        XCTAssertEqual(LoomMockupPresentation.resolve(flag: "modal", meta: LoomRecord()), .modal)
        XCTAssertEqual(LoomMockupPresentation.resolve(flag: "bogus", meta: LoomRecord(["presentation": .string("modal")])), .modal)
        XCTAssertEqual(LoomMockupPresentation.modal.screenPresentation, "modal")
        XCTAssertEqual(LoomMockupPresentation.page.screenPresentation, "push")
    }

    func testInspectorMockCommandIsReadOnly() {
        XCTAssertFalse(DevInspectorCommand.mock.needsInput)
        let request = DevInspectorRequest.parse(Data("{\"token\":\"t\",\"cmd\":\"mock\",\"action\":\"open\",\"name\":\"example\"}".utf8), token: "t", inputAllowed: false)
        guard case let .success(parsed) = request else { return XCTFail("\(request)") }
        XCTAssertEqual(parsed.command, .mock)
        XCTAssertEqual(parsed.string("name"), "example")
    }

    func testImagesResolveOnlyInsideTheFolder() throws {
        try write("logo.png", "")
        let images = LoomMockupImages(folder: LoomMockupFolder(directory: directory), fallback: nil)
        XCTAssertTrue(images.handles("mockup:logo.png"))
        XCTAssertNotNil(images.url("mockup:logo.png"))
        XCTAssertNil(images.url("mockup:../logo.png"))
        XCTAssertNil(images.url("mockup:missing.png"))
        XCTAssertFalse(images.handles("icon.next"))
    }
}
#endif
