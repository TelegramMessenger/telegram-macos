import argparse
import os
from pathlib import Path
import subprocess
import tempfile


root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument("--drag-source", type=Path, default=root / "packages/ChatUI/Sources/ChatUI/ChatMediaContentView.swift")
parser.add_argument("--preview-source", type=Path, default=root / "packages/GalleryUI/Sources/GalleryUI/QuickLookPreview.swift")
args = parser.parse_args()


def block(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


with tempfile.TemporaryDirectory(prefix="lockdown-files-") as temporary:
    harness = Path(temporary)
    sources = harness / "Sources/FileActionsHarness"
    tests = harness / "Tests/FileActionsHarnessTests"
    sources.mkdir(parents=True)
    tests.mkdir(parents=True)
    (harness / "Package.swift").write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "FileActionsHarness", platforms: [.macOS(.v12)], products: [.library(name: "FileActionsHarness", targets: ["FileActionsHarness"])], targets: [.target(name: "FileActionsHarness"), .testTarget(name: "FileActionsHarnessTests", dependencies: ["FileActionsHarness"])])
''')
    (sources / "LockdownMode.swift").write_text((root / "packages/LockdownMode/Sources/LockdownMode/LockdownMode.swift").read_text())
    production = (root / "packages/TelegramMediaUtils/Sources/TelegramMediaUtils/LockdownFileActions.swift").read_text()
    classification = production[production.index("private let previewWarningExtensions"):production.index("public func confirmLockdownFileAction")]
    temporary_copy = production[production.index("public func lockdownFileTemporaryCopy"):production.index("func confirmLockdownFileDownload")]
    adapters = '''import Foundation
public struct TelegramMediaFile {
    public let fileName: String?
    public let mimeType: String
    public init(fileName: String, mimeType: String) { self.fileName = fileName; self.mimeType = mimeType }
}
public final class Window {
    public var confirmations: [(Bool) -> Void] = []
    public var blocks: [String] = []
}
public func confirmLockdownAction(for window: Window, title: String, information: String, action: String, completion: @escaping (Bool) -> Void) {
    window.confirmations.append(completion)
}
func alert(for window: Window, info: String) { window.blocks.append(info) }
enum L {
    enum alert {
        static let ok = "OK"
    }
    enum quickLook {
        static let preview = "File"
        static let previewRiskyFileBlocked = "Risky File"
        static let previewShowInFinder = "Show in Finder"
        static func previewRiskyFileBlockedInfo(_ name: String) -> String { name }
    }
}
struct TestStrings {
    let alertOK = L.alert.ok
    let quickLookPreview = L.quickLook.preview
    let quickLookPreviewRiskyFileBlocked = L.quickLook.previewRiskyFileBlocked
    let quickLookPreviewShowInFinder = L.quickLook.previewShowInFinder
    func quickLookPreviewRiskyFileBlockedInfo(_ name: String) -> String { L.quickLook.previewRiskyFileBlockedInfo(name) }
}
func strings() -> TestStrings { TestStrings() }
extension String { var nsstring: NSString { self as NSString } }
func fileExt(_ mimeType: String) -> String? {
    ["text/html": "html", "image/svg+xml": "svg", "text/plain": "txt"][mimeType]
}
enum MediaBoxContent {
    static func temporaryCopy(path: String, fileName: String) -> String? {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent(fileName)
            try FileManager.default.copyItem(atPath: path, toPath: destination.path)
            return destination.path
        } catch { return nil }
    }
}
enum FileQuarantine { static func mark(_ path: String) {} }
'''
    confirmation = production[production.index("public func confirmLockdownFileAction"):production.index("public func lockdownFileTemporaryCopy")]
    shared_source = (root / "packages/LockdownDialogs/Sources/LockdownDialogs/LockdownCategoryAuthorization.swift").read_text()
    shared_confirmation = shared_source[shared_source.index("public func confirmLockdownCategory"):shared_source.index("public func confirmLockdownDestructiveAction")]
    (sources / "LockdownFileActions.swift").write_text(adapters + classification + shared_confirmation + confirmation + temporary_copy)
    regression_tests = (root / "packages/TelegramMediaUtils/Tests/TelegramMediaUtilsTests/LockdownFileActionsTests.swift").read_text()
    for dependency in ["import Postbox\n", "import TelegramCore\n", "@testable import LockdownMode\n"]:
        regression_tests = regression_tests.replace(dependency, "")
    regression_tests = regression_tests.replace("@testable import TelegramMediaUtils", "@testable import FileActionsHarness")
    constructor_start = regression_tests.index("        return TelegramMediaFile(")
    constructor_end = regression_tests.index("\n", constructor_start)
    regression_tests = regression_tests[:constructor_start] + "        return TelegramMediaFile(fileName: name, mimeType: mimeType)" + regression_tests[constructor_end:]
    (tests / "LockdownFileActionsTests.swift").write_text(regression_tests)
    drag_source = args.drag_source.read_text()
    pasteboard_start = drag_source.index("    public func pasteboard(")
    pasteboard_end = drag_source.index("    public override func layout()", pasteboard_start)
    pasteboard = drag_source[pasteboard_start:pasteboard_end].replace("public func", "func")
    drag_tests = Path(__file__).with_name("DragExportTests.swift.in").read_text().replace("__PASTEBOARD__", pasteboard)
    (tests / "DragExportTests.swift").write_text(drag_tests)
    preview = args.preview_source.read_text()
    preview_tests = Path(__file__).with_name("QuickLookMismatchTests.swift.in").read_text()
    preview_tests = preview_tests.replace("__CONTENT_INSPECTION__", preview[preview.index("enum FileContentKind"):preview.index("private class QuickLookPreviewItem")])
    preview_tests = preview_tests.replace("__MISMATCH__", block(preview, "if let file = strongSelf.media as? TelegramMediaFile {"))
    preview_tests = preview_tests.replace("__REFUSE__", block(preview, "    static func refuseInLockdown("))
    (tests / "QuickLookMismatchTests.swift").write_text(preview_tests)
    environment = dict(os.environ)
    environment["CLANG_MODULE_CACHE_PATH"] = str(harness / "clang-cache")
    environment["SWIFTPM_MODULECACHE_OVERRIDE"] = str(harness / "swift-cache")
    subprocess.run(["swift", "test", "--disable-sandbox", "--package-path", str(harness), "--scratch-path", str(harness / ".build")], env=environment, check=True)
