import Dispatch
import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest

final class WindowsFilePanelsTests: XCTestCase {
    private let driver = FakeDriver()
    private var results: [String] = []
    private lazy var panels = WindowsFilePanels(driver: driver, deliver: { $0() })

    func testPhotoSelectionUsesSharedMediaRequest() throws {
        let window = FakeWindow(windowHandle: 42)
        var counts: [Int] = []
        let panel = try XCTUnwrap((panels as PlatformFilePanels).choosePhotos(limit: 1, in: window) { counts.append($0.count) })
        XCTAssertEqual(driver.requests.last?.mode, .open)
        XCTAssertEqual(driver.requests.last?.ownerWindowHandle, 42)
        XCTAssertEqual(driver.requests.last?.options.contains(.allowMultiSelect), false)
        let extensions = mediaFileExtensions(for: "public.image") + mediaFileExtensions(for: "public.movie")
        let pattern = extensions.map { "*.\($0)" }.joined(separator: ";")
        XCTAssertEqual(driver.requests.last?.filters, [WindowsFileFilter(name: "Images, Videos", pattern: pattern)])
        panel.cancel()
        driver.respond(.chosen(["C:\\late.jpg"]))
        XCTAssertEqual(counts, [0])
        XCTAssertEqual(driver.cancelledSessions, 1)
    }

    func testPhotoSelectionCopiesOrderedMediaUpToLimit() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        var sources = ["first.jpg", "second.mov", "a.m4v", "b.MKV", "c.webm", "d.Avi", "e.3GP", "f.HEIF", "g.ico", "h.svg", "i.QT", "j.PsD", "k.JFIF"].map { folder.appendingPathComponent($0) }
        let image = sources[0]
        var expected: [Data?] = []
        for (index, source) in sources.enumerated() {
            let data = Data([UInt8(index + 1)])
            try data.write(to: source)
            expected.append(data)
        }
        #if !os(Windows)
        for target in [image, folder, folder.appendingPathComponent("missing")] {
            let link = folder.appendingPathComponent("link\(sources.count).jpg")
            try files.createSymbolicLink(at: link, withDestinationURL: target)
            sources.append(link)
            expected.append(target == image ? Data([1]) : nil)
        }
        #endif
        let selection = [folder.appendingPathComponent("skip.txt")] + sources + [image]
        #if os(Windows)
        let paths = try selection.map { try XCTUnwrap(WindowsFilePath.windowsPath(from: $0)) }
        #else
        let paths = selection.map { "\\" + $0.path.replacingOccurrences(of: "/", with: "\\") }
        #endif
        let window = FakeWindow(windowHandle: 42)
        var photos: [PlatformPhoto] = []
        _ = panels.choosePhotos(limit: sources.count + 1, in: window) { photos = $0 }
        XCTAssertEqual(driver.requests.last?.options.contains(.allowMultiSelect), true)
        driver.respond(.chosen(paths))
        XCTAssertEqual(photos.count, sources.count + 1)
        XCTAssertNil(photos.removeFirst().copy(into: folder) { XCTAssertNil($0) })
        for (index, (photo, data)) in zip(photos, expected).enumerated() {
            let source = sources[index]
            let copied = expectation(description: source.lastPathComponent)
            _ = photo.copy(into: folder) { url in
                defer { copied.fulfill() }
                guard let data else { return XCTAssertNil(url) }
                guard let url else { return XCTFail("Missing copy") }
                XCTAssertFalse(sources.contains(url))
                XCTAssertEqual(url.pathExtension, source.pathExtension)
                let attributes = try? files.attributesOfItem(atPath: url.path)
                XCTAssertEqual(attributes?[.type] as? FileAttributeType, .typeRegular)
                XCTAssertEqual(try? Data(contentsOf: url), data)
            }
            wait(for: [copied], timeout: 5)
            if let data { XCTAssertEqual(try Data(contentsOf: source), data) }
        }
    }

    func testFileTypeNormalizationAndRegistryKeys() {
        let lookup = WindowsFileTypeLookup.self
        XCTAssertEqual(lookup.mimeType(forExtension: " .JPG\n") { name, path in
            XCTAssertEqual(name, "Content Type")
            XCTAssertEqual(path, ".jpg")
            return " IMAGE/JPEG\n"
        }, "image/jpeg")
        XCTAssertEqual(lookup.filenameExtension(forMIMEType: " IMAGE/JPEG\n") { name, path in
            XCTAssertEqual(name, "Extension")
            XCTAssertEqual(path, "MIME\\Database\\Content Type\\image/jpeg")
            return " .JPG\n"
        }, "jpg")
        XCTAssertEqual(lookup.filenameExtension(forMIMEType: "video/mp4") { _, _ in ".MP4" }, "mp4")
        for ext in ["", " ", ".", "...", "../jpg", "a\\b", "j\0pg", "a..b"] {
            XCTAssertNil(lookup.mimeType(forExtension: ext) { _, _ in "image/jpeg" })
            XCTAssertNil(lookup.filenameExtension(forMIMEType: "image/jpeg") { _, _ in ext })
        }
        for type in ["", " ", "image", "image/", "/jpeg", "a/b/c", "image/..", "image/j\\pg", "image/j\0pg", "a/ b"] {
            XCTAssertNil(lookup.filenameExtension(forMIMEType: type) { _, _ in ".jpg" })
            XCTAssertNil(lookup.mimeType(forExtension: "jpg") { _, _ in type })
        }
    }

    #if os(Windows)
    func testMIMEQueriesUseWindowsRegistry() {
        let service: PlatformFilePanels = panels
        XCTAssertEqual(service.mimeType(forExtension: ".JPG"), "image/jpeg")
        XCTAssertEqual(service.filenameExtension(forMIMEType: "IMAGE/JPEG").flatMap(Platform.current.application.typeIdentifier(forFileExtension:)), "public.jpeg")
    }
    #endif

    func testOpenFolderAndSaveDialogs() {
        XCTAssertFalse((panels as PlatformFilePanels).choosesFoldersWithFiles)
        open(PlatformOpenPanelRequest(allowsMultipleSelection: true))
        XCTAssertEqual(driver.requests.map(\.mode), [.open])
        driver.respond(.chosen(["C:\\b.txt", "C:\\а.txt", "C:\\b.txt"]))
        driver.respond(.cancelled)

        open(PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true))
        XCTAssertEqual(driver.requests.last?.options.contains(.pickFolders), true)
        driver.respond(.chosen(["C:\\Folder"]))

        panels.save(PlatformSavePanelRequest(nameFieldStringValue: "a.txt", allowedFileExtensions: ["txt"]), host: .modal) { [self] in
            results.append(describe($0) { $0.absoluteString })
        }
        XCTAssertEqual(driver.requests.last?.mode, .save)
        XCTAssertEqual(driver.requests.last?.fileName, "a.txt")
        driver.respond(.chosen(["C:\\a.txt"]))
        XCTAssertEqual(results, ["file:///C:/b.txt,file:///C:/%D0%B0.txt,file:///C:/b.txt", "file:///C:/Folder/", "file:///C:/a.txt"])
        XCTAssertEqual(driver.cancelledSessions, 0)
    }

    func testSynchronousCompletionCancelDuringPresentAndFailures() {
        driver.immediateResponse = .chosen(["C:\\sync.txt"])
        open()
        driver.immediateResponse = nil

        var panelRef: PlatformPanel?
        driver.onPresent = { panelRef?.cancel() }
        _ = panels.open(PlatformOpenPanelRequest(), host: .modal, willPresent: { panelRef = $0 }) { [self] in
            results.append(describe($0) { "\($0)" })
        }
        driver.onPresent = nil

        driver.returnsNilSession = true
        open()
        driver.returnsNilSession = false
        open()
        driver.respond(.chosen(["relative\\bad.txt"]))
        XCTAssertEqual(results, ["file:///C:/sync.txt", "cancelled", "failed", "failed"])
        XCTAssertEqual(driver.cancelledSessions, 1)
    }

    func testSheetOwnerHandleAndParentClose() {
        let window = FakeWindow(windowHandle: 42)
        panels.open(PlatformOpenPanelRequest(), host: .sheet(window: window)) { [self] in
            results.append(describe($0) { _ in "sheet" })
        }
        XCTAssertEqual(driver.requests.last?.ownerWindowHandle, 42)
        window.close()
        XCTAssertEqual(results, ["cancelled"])
        XCTAssertEqual(driver.cancelledSessions, 1)
        XCTAssertEqual(window.observers, 0)
    }

    func testPanelsWithoutASheetBelongToTheOwner() {
        let owner = FakeWindow(windowHandle: 7), sheet = FakeWindow(windowHandle: 42)
        let panels = WindowsFilePanels(driver: driver, owner: owner, deliver: { $0() })
        panels.open(PlatformOpenPanelRequest(), host: .floating) { [self] in results.append(describe($0) { _ in "open" }) }
        panels.save(PlatformSavePanelRequest(), host: .modal) { [self] in results.append(describe($0) { _ in "save" }) }
        panels.open(PlatformOpenPanelRequest(), host: .sheet(window: sheet)) { [self] in results.append(describe($0) { _ in "sheet" }) }
        XCTAssertEqual(driver.requests.map(\.ownerWindowHandle), [7, 7, 42])
        owner.close()
        XCTAssertEqual(results, ["cancelled", "cancelled"])
        XCTAssertEqual(sheet.observers, 1)
    }

    @discardableResult
    private func open(_ request: PlatformOpenPanelRequest = PlatformOpenPanelRequest()) -> PlatformPanel {
        panels.open(request, host: .modal) { [self] in
            results.append(describe($0) { $0.map(\.absoluteString).joined(separator: ",") })
        }
    }
}

private func describe<Value>(_ result: PlatformPanelResult<Value>, _ value: (Value) -> String) -> String {
    switch result {
    case let .chosen(chosen): return value(chosen)
    case .cancelled: return "cancelled"
    case .failed: return "failed"
    }
}

private final class FakeWindow: WindowsParentWindow {
    let windowHandle: UInt64
    private var handlers: [UUID: () -> Void] = [:]
    init(windowHandle: UInt64) { self.windowHandle = windowHandle }
    var observers: Int { handlers.count }
    func observeClose(_ handler: @escaping () -> Void) -> PlatformObservation {
        let id = UUID()
        handlers[id] = handler
        return PlatformBlockObservation { [weak self] in self?.handlers[id] = nil }
    }
    func close() { Array(handlers.values).forEach { $0() } }
}

private final class FakeSession: WindowsFileDialogSession {
    private let onCancel: () -> Void
    init(onCancel: @escaping () -> Void) { self.onCancel = onCancel }
    func cancel() { onCancel() }
}

private final class FakeDriver: WindowsFileDialogDriver {
    private let lock = NSLock()
    var requests: [WindowsFileDialogRequest] = []
    private var completions: [(WindowsFileDialogResponse) -> Void] = []
    private var cancelCount = 0
    var returnsNilSession = false
    var immediateResponse: WindowsFileDialogResponse?
    var onPresent: (() -> Void)?

    var cancelledSessions: Int { lock.withLock { cancelCount } }

    func present(_ request: WindowsFileDialogRequest, completion: @escaping (WindowsFileDialogResponse) -> Void) -> WindowsFileDialogSession? {
        let (returnsNil, immediate, hook) = lock.withLock { () -> (Bool, WindowsFileDialogResponse?, (() -> Void)?) in
            requests.append(request)
            completions.append(completion)
            return (returnsNilSession, immediateResponse, onPresent)
        }
        if let hook { hook() }
        if returnsNil { return nil }
        if let immediate { completion(immediate) }
        return FakeSession { [self] in lock.withLock { cancelCount += 1 } }
    }

    func respond(_ response: WindowsFileDialogResponse, at index: Int? = nil) {
        let completion: ((WindowsFileDialogResponse) -> Void)? = lock.withLock {
            guard !completions.isEmpty else { return nil }
            let target = index ?? (completions.count - 1)
            return completions.indices.contains(target) ? completions[target] : nil
        }
        completion?(response)
    }
}
