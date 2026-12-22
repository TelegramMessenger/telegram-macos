import AppKit
import CryptoKit
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
@_spi(LoomTools) @testable import LoomUI

final class ShareCommentInputTests: XCTestCase {
    private static let shots = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("share-comment-golden.json")
    private static let macOS = String(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    private let none = NSRange(location: NSNotFound, length: 0)
    private var input = ShareCommentInput(), sent: [String] = [], window: NSWindow!, view: LoomView!

    override func tearDown() {
        window?.close()
        (window, view) = (nil, nil)
        super.tearDown()
    }

    private func mount(_ comment: String = "", peers: [String] = [], theme: LoomTheme = .light, font: Double = 13) throws {
        window?.close()
        (input, sent) = (ShareCommentInput(), [])
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("TelegramShare/Loom/share.extension.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.bindAction("shareExtension.insertNewline") { [unowned self] (_: LoomCall) in input.insertNewline() }
        libraries.bindAction("shareExtension.send") { [unowned self] (_: [Int64], _: LoomRecord, comment: String, _: LoomCall) in sent.append(comment) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        var context = LoomUIContext(theme: theme, localize: { $0 == "PreviewSender.CommentPlaceholder" ? "Add a comment..." : $0 })
        context.libraries = libraries
        view = LoomView(document: document, context: context, initialState: ["comment": .string(comment), "commentFontSize": .double(font), "selectedPeerIds": .list(peers.map(Value.string))], frame: NSRect(x: 0, y: 0, width: 400, height: 320), trust: .app)
        window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        window.contentView = view
        input.view = view
        settle()
    }

    private func settle() {
        view.updateNow()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        view.updateNow()
    }

    private func edit() throws -> NSTextView {
        XCTAssertTrue(view.focusField(id: "comment"))
        return try XCTUnwrap(window.firstResponder as? NSTextView)
    }

    private func height() throws -> CGFloat { view.rect(of: try XCTUnwrap(view.element(id: "commentBar"))).height - 1 }
    private var comment: String? { view.runtime.value(of: "comment")?.text }

    private func takesReturn(_ code: UInt16, _ flags: NSEvent.ModifierFlags, in window: NSWindow) throws -> Bool {
        input.takesReturn(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: code)))
    }

    func testReturnSendsAddsALineOrStaysWithTheInputMethod() throws {
        for code: UInt16 in [36, 76] {
            for flags: NSEvent.ModifierFlags in [[], .shift, .option, .control, .command] {
                for peers in [[], ["10"]] {
                    let label = "\(code) \(flags.rawValue) \(peers)"
                    try mount("ab", peers: peers)
                    XCTAssertFalse(try takesReturn(code, flags, in: window), label)
                    let editor = try edit()
                    editor.setSelectedRange(NSRange(location: 1, length: 0))
                    XCTAssertTrue(try takesReturn(code, flags, in: window), label)
                    settle()
                    XCTAssertEqual(comment, peers.isEmpty ? "a\nb" : "ab", label)
                    XCTAssertEqual(sent, peers.isEmpty ? [] : ["ab"], label)
                    editor.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
                    settle()
                    let marked = editor.string
                    XCTAssertEqual(try takesReturn(code, flags, in: window), flags == .command, label)
                    XCTAssertEqual([editor.string, comment], [marked, marked], label)
                    XCTAssertTrue(editor.hasMarkedText(), label)
                    XCTAssertEqual(sent.count, peers.count, label)
                }
            }
        }
        try mount("ab", peers: ["10"])
        _ = try edit()
        XCTAssertFalse(try takesReturn(0, [], in: window))
        XCTAssertFalse(try takesReturn(36, [], in: NSWindow()))
    }

    func testPasteUndoAndWheelKeepTheCommentAndCaret() throws {
        try mount()
        let editor = try edit(), text = (1...30).map { "line \($0)" }.joined(separator: "\n"), board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString(text, forType: .string)
        XCTAssertTrue(editor.readSelection(from: board, type: .string))
        settle()
        XCTAssertEqual(comment, text)
        let clip = try XCTUnwrap(editor.superview as? NSClipView), bottom = clip.bounds.minY
        XCTAssertGreaterThanOrEqual(clip.bounds.maxY, editor.frame.maxY)
        for (delta, expected) in [(60, bottom - 60), (9000, -clip.contentInsets.top), (-9000, bottom)] {
            let point = window.convertPoint(toScreen: clip.convert(NSPoint(x: 20, y: clip.bounds.midY), to: nil))
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(delta), wheel2: 0, wheel3: 0))
            event.location = CGPoint(x: point.x, y: try XCTUnwrap(NSScreen.screens.first).frame.height - point.y)
            editor.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)))
            XCTAssertEqual(clip.bounds.minY, expected, accuracy: 0.5, "\(delta)")
        }
        editor.undoManager?.undo()
        settle()
        XCTAssertEqual(comment, editor.string)
        XCTAssertEqual([comment, "\(try height())"], ["", "50.0"])
    }

    func testHeightStaysBetween50And180Points() throws {
        for (font, expected) in [(11.0, [50, 50, 50, 62, 179]), (13, [50, 50, 58, 74, 170]), (14, [50, 50, 61, 78, 180]), (18, [50, 52, 73, 94, 157])] as [(Double, [CGFloat])] {
            let heights = try [1, 2, 3, 4, 30].map { lines -> CGFloat in
                try mount(Array(repeating: "line", count: lines).joined(separator: "\n"), font: font)
                return try height()
            }
            XCTAssertEqual(heights, expected, "\(font)")
        }
    }

    func testDayAndNightSnapshots() throws {
        var shots: [String: String] = [:]
        for (name, text) in [("empty", ""), ("short", "See you at noon"), ("full", (1...30).map { "line \($0)" }.joined(separator: "\n"))] {
            for (theme, colors) in [("day", LoomTheme.light), ("night", .dark)] {
                try mount(text, theme: colors)
                XCTAssertEqual(view.element(id: "commentPlaceholder") != nil, text.isEmpty)
                let image = try XCTUnwrap(view.snapshotImage(scale: 2, drawsNativeControls: true)), bar = view.rect(of: try XCTUnwrap(view.element(id: "commentBar")))
                let crop = try XCTUnwrap(image.cropping(to: bar.applying(CGAffineTransform(scaleX: 2, y: 2))))
                let png = try XCTUnwrap(NSBitmapImageRep(cgImage: crop).representation(using: .png, properties: [:]))
                shots["\(name)-\(theme)"] = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
                if let folder = ProcessInfo.processInfo.environment["SHARE_COMMENT_SHOTS"] { try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(theme).png")) }
            }
        }
        XCTAssertEqual(Set(shots.values).count, 6)
        let golden = try JSONDecoder().decode([String: [String: String]].self, from: Data(contentsOf: Self.shots))
        guard let expected = golden[Self.macOS] else { throw XCTSkip("No golden shots for macOS \(Self.macOS)") }
        XCTAssertEqual(shots, expected)
    }
}
