import Cocoa
import SwiftSignalKit
import XCTest

private enum SecureIdValueKey: Hashable { case passport, driversLicense }
private var completions: [String: (NSImage?) -> Void] = [:]
private var encodings: [ObjectIdentifier: (String) -> Void] = [:]
private func isolatedImageSignal(_ url: URL) -> Signal<NSImage?, NoError> {
    Signal { subscriber in
        completions[url.path] = { subscriber.putNext($0); subscriber.putCompletion() }
        return EmptyDisposable
    }
}
private func putToTemp(image: NSImage) -> Signal<String, NoError> {
    Signal { subscriber in
        encodings[ObjectIdentifier(image)] = { subscriber.putNext($0); subscriber.putCompletion() }
        return EmptyDisposable
    }
}

__HELPER__

final class PassportImageImportTests: XCTestCase {
    override func setUp() {
        completions = [:]
        encodings = [:]
    }
    private func finish(_ path: String, image: NSImage? = NSImage(size: CGSize(width: 10, height: 10))) {
        completions.removeValue(forKey: path)?(image)
    }
    func testReplacingSameFieldSuppressesPreviousDecode() {
        let imports = PassportImageImports()
        var values: [String] = []
        imports.load(file: "/first", field: .passport, kind: .front) { _ in values.append("first") }
        imports.load(file: "/second", field: .passport, kind: .front) { _ in values.append("second") }
        finish("/second")
        finish("/first")
        XCTAssertEqual(values, ["second"])
    }
    func testFieldAndDocumentKindsRemainIndependent() {
        let imports = PassportImageImports()
        var values: [String] = []
        imports.load(file: "/front", field: .passport, kind: .front) { _ in values.append("front") }
        imports.load(file: "/back", field: .passport, kind: .back) { _ in values.append("back") }
        imports.load(file: "/license", field: .driversLicense, kind: .front) { _ in values.append("license") }
        imports.cancel(field: .passport, kind: .front)
        finish("/front")
        finish("/back")
        finish("/license")
        XCTAssertEqual(values, ["back", "license"])
    }
    func testClosingEditorDropsPendingAndNewImports() {
        let imports = PassportImageImports()
        imports.load(file: "/front", field: .passport, kind: .front) { _ in XCTFail("closed editor updated") }
        imports.dispose()
        finish("/front")
        imports.load(file: "/late-picker", field: .passport, kind: .front) { _ in XCTFail("late picker updated closed editor") }
        XCTAssertNil(completions["/late-picker"])
        finish("/late-picker")
    }
    func testSelfieCancellationCoversEncodingAfterDecode() {
        let imports = PassportImageImports()
        let image = NSImage(size: CGSize(width: 10, height: 10))
        imports.loadTemporary(file: "/selfie", field: .passport, kind: .selfie) { _ in XCTFail("cancelled selfie updated") }
        finish("/selfie", image: image)
        XCTAssertNotNil(encodings[ObjectIdentifier(image)])
        imports.cancel(field: .passport, kind: .selfie)
        encodings.removeValue(forKey: ObjectIdentifier(image))?("/encoded")
    }
    func testInvalidInputNeverPublishes() {
        let imports = PassportImageImports()
        imports.load(file: "/invalid", field: .passport, kind: .front) { _ in XCTFail("invalid image published") }
        imports.loadTemporary(file: "/invalid-selfie", field: .passport, kind: .selfie) { _ in XCTFail("invalid selfie published") }
        finish("/invalid", image: nil)
        finish("/invalid-selfie", image: nil)
        XCTAssertTrue(encodings.isEmpty)
    }
    func testDeinitCancelsPendingImport() {
        var imports: PassportImageImports? = PassportImageImports()
        weak var weakImports = imports
        imports?.load(file: "/front", field: .passport, kind: .front) { _ in XCTFail("released editor updated") }
        imports = nil
        XCTAssertNil(weakImports)
        finish("/front")
    }
}
