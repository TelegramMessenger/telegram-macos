import AppKit
import CoreText
import XCTest
@testable import LoomCore
import LoomTelegram
import LoomCompiler
@_spi(LoomDiagnostics) @testable import LoomUI

final class ChatInputAccessoryHostTextTests: XCTestCase {
    private let behaviors = [
        "The accessory header and message draw the registered CTLine objects in the renderer-installed text boxes, with no Loom shaping",
        "A frame change with unchanged registrations keeps the installed boxes and shapes nothing",
        "A fractional slot width below the ceiled host width still draws the host box",
        "An unregistered host span draws its one-record fallback text in the same element",
        "A presentation update that registers new-palette text, handles the new record and assigns the new theme renders nothing until it ends and then installs the new lines",
        "A day, night, day presentation sequence installs each step's lines and generations in order",
        "A nested presentation update joins the outer one",
        "A screen-first theme switch draws the fallback until the new-palette registration is handled",
        "Two accessories with separate scopes keep their registrations when the other scope is removed, and both release their entries without a hold",
    ]

    private struct Field {
        let name: String
        let id: String
        let text: String
        let layout: LoomHostTextLayout
        let generation: UInt64
    }

    private let scopes = ["chatAccessoryTest.main", "chatAccessoryTest.a", "chatAccessoryTest.b"]

    override func tearDown() {
        for scope in scopes { LoomHostText.shared.removeScope(scope) }
        super.tearDown()
    }

    private func document() throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.accessory.loomb")
        return try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
    }

    private func ink(_ theme: LoomTheme) -> NSColor {
        theme.identity == LoomTheme.dark.identity ? NSColor(srgbRed: 0.9, green: 0.92, blue: 0.95, alpha: 1) : NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 1)
    }

    private func hostLayout(_ text: String, font: NSFont, color: NSColor, theme: LoomTheme) throws -> LoomHostTextLayout {
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let line = CTLineCreateWithAttributedString(string)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let height = ceil(ascent + descent)
        return try XCTUnwrap(LoomHostTextLayout(
            lines: [line], origins: [CGPoint(x: 0, y: ceil(ascent))], size: CGSize(width: width, height: height),
            lineHeight: height, string: string, paletteIdentity: theme.identity, supported: true
        ))
    }

    private func register(_ scope: String, revision: Int, theme: LoomTheme, header: String, message: String) throws -> [Field] {
        let color = ink(theme)
        let specs: [(String, String, NSFont)] = [
            ("header", header, NSFont.systemFont(ofSize: 13, weight: .medium)),
            ("message", message, NSFont.systemFont(ofSize: 13)),
        ]
        return try specs.map { name, text, font in
            let layout = try hostLayout(text, font: font, color: color, theme: theme)
            let id = "\(scope)/\(name).\(revision)"
            return Field(name: name, id: id, text: text, layout: layout, generation: LoomHostText.shared.register(id, layout))
        }
    }

    private func span(_ field: Field, registered: Bool = true) -> Value {
        var record: LoomRecord = [
            "text": .string(field.text), "size": .double(13), "weight": .string(field.name == "header" ? "medium" : "regular"),
            "color": .string("#1a334dff"), "italic": .bool(false), "mono": .bool(false), "host": .string(field.id),
        ]
        if registered { record["gen"] = .int(Int(field.generation)) }
        return .list([.record(record)])
    }

    private func value(_ fields: [Field], headerW: Double? = nil, width: Double = 380, registered: Bool = true) -> Value {
        let header = fields[0]
        let message = fields[1]
        let content: LoomRecord = [
            "line": .string("chatAccessory:line:1:64"), "lineX": .double(10), "lineY": .double(5), "lineH": .double(32),
            "header": span(header, registered: registered), "headerX": .double(10), "headerY": .double(5),
            "headerW": .double(headerW ?? Double(header.layout.size.width)),
            "message": span(message, registered: registered), "messageX": .double(10), "messageY": .double(21),
            "messageW": .double(Double(message.layout.size.width)),
            "poll": .string(""), "pollX": .double(0), "pollY": .double(0), "pollW": .double(0), "pollH": .double(0),
            "quote": .string(""), "quoteX": .double(0), "quoteY": .double(0), "quoteW": .double(0), "quoteH": .double(0),
            "label": .string("Reply to \(header.text)"),
        ]
        return .record([
            "width": .double(width), "height": .double(42), "dismiss": .string(""), "dismissX": .double(0), "dismissY": .double(0),
            "dismissW": .double(0), "dismissH": .double(0), "hasTap": .bool(true), "dismissLabel": .string("Discard prepared content"),
            "content": .record(content),
        ])
    }

    private func mount(_ value: Value, theme: LoomTheme = .light) throws -> LoomView {
        let view = LoomView(document: try document(), theme: theme, initialState: ["acc": value],
                            frame: NSRect(x: 0, y: 0, width: 380, height: 42), trust: .app, rendersInitially: false)
        view.updateNow()
        return view
    }

    private func textElement(_ view: LoomView, _ text: String) -> Element? {
        var found: Element?
        view.runtime.root.forEachDescendant { element in
            guard element.kind == .text, case let .record(span)? = element.style.spans.asList?.first,
                  span["text"]?.asString == text else { return }
            found = element
        }
        return found
    }

    private func installedBox(_ view: LoomView, _ text: String) throws -> TextBox {
        let element = try XCTUnwrap(textElement(view, text))
        let layer = try XCTUnwrap(element.renderObject as? TextLayer)
        let box = try XCTUnwrap(layer.box)
        XCTAssertTrue(box === element.textLayout as? TextBox)
        return box
    }

    private func assertInstalled(_ view: LoomView, _ fields: [Field], file: StaticString = #filePath, line: UInt = #line) throws {
        for field in fields {
            let element = try XCTUnwrap(textElement(view, field.text), file: file, line: line)
            let installed = try XCTUnwrap(view.installedTextForLab(element), "\(field.name) has no installed text", file: file, line: line)
            XCTAssertEqual(installed.id, field.id, field.name, file: file, line: line)
            XCTAssertEqual(installed.generation, field.generation, field.name, file: file, line: line)
            XCTAssertEqual(installed.palette, view.theme.identity, field.name, file: file, line: line)
            XCTAssertEqual(installed.lines.count, field.layout.lines.count, field.name, file: file, line: line)
            for (actual, expected) in zip(installed.lines, field.layout.lines) {
                XCTAssertTrue(actual === expected, "\(field.name) draws the registered CTLine", file: file, line: line)
            }
            XCTAssertEqual(installed.origins, field.layout.origins, field.name, file: file, line: line)
            XCTAssertEqual(installed.size, field.layout.size, field.name, file: file, line: line)
            XCTAssertEqual(installed.text, field.text, field.name, file: file, line: line)
            XCTAssertTrue(installed.submitted, "\(field.name) box is the one submitted to its layer", file: file, line: line)
        }
    }

    func testInstalledBoxesDrawTheRegisteredHeaderAndMessageLines() throws {
        let fields = try register("chatAccessoryTest.main", revision: 0, theme: .light, header: "Alice Cooper", message: "Where shall we meet tomorrow?")
        let view = try mount(value(fields))
        try assertInstalled(view, fields)
        XCTAssertEqual(view.textShapings, 0, behaviors[0])
    }

    func testFrameChangeKeepsTheInstalledBoxesWithoutShaping() throws {
        let fields = try register("chatAccessoryTest.main", revision: 0, theme: .light, header: "Alice Cooper", message: "Another message to answer")
        let view = try mount(value(fields))
        let before = try fields.map { try installedBox(view, $0.text) }
        view.frame = NSRect(x: 0, y: 0, width: 360, height: 42)
        view.runtime.set("acc", value(fields, width: 360))
        view.updateNow()
        let after = try fields.map { try installedBox(view, $0.text) }
        for (a, b) in zip(before, after) { XCTAssertTrue(a === b, behaviors[1]) }
        try assertInstalled(view, fields)
        XCTAssertEqual(view.textShapings, 0, behaviors[1])
    }

    func testFractionalSlotBelowTheCeiledWidthStillDrawsTheHostBox() throws {
        let fields = try register("chatAccessoryTest.main", revision: 0, theme: .light, header: "Alice Cooper", message: "A message being edited")
        let fractional = Double(fields[0].layout.size.width) - 0.4
        let view = try mount(value(fields, headerW: fractional))
        try assertInstalled(view, fields)
        XCTAssertEqual(view.textShapings, 0, behaviors[2])
    }

    func testUnregisteredHostSpanDrawsItsFallbackInTheSameElement() throws {
        let fields = try register("chatAccessoryTest.main", revision: 0, theme: .light, header: "Alice Cooper", message: "Meet me at the station")
        let view = try mount(value(fields))
        let element = try XCTUnwrap(textElement(view, fields[1].text))
        try assertInstalled(view, fields)

        LoomHostText.shared.unregister(fields[1].id)
        view.runtime.set("acc", value(fields, registered: false))
        view.updateNow()

        XCTAssertTrue(textElement(view, fields[1].text) === element, behaviors[3])
        let fallback = try installedBox(view, fields[1].text)
        XCTAssertNil(fallback.key.host, behaviors[3])
        XCTAssertEqual(fallback.string as String, fields[1].text, behaviors[3])
        XCTAssertFalse(fallback.lines.first === fields[1].layout.lines.first, behaviors[3])
        let header = try installedBox(view, fields[0].text)
        XCTAssertEqual(header.key.host?.id, fields[0].id, "the registered header stays hosted")
        XCTAssertTrue(header.lines.first === fields[0].layout.lines.first)
    }

    func testPresentationUpdateInstallsTheNewPaletteLinesWithoutRenderingInside() throws {
        let day = try register("chatAccessoryTest.main", revision: 0, theme: .light, header: "Alice Cooper", message: "Day message")
        let view = try mount(value(day))
        try assertInstalled(view, day)
        let night = try register("chatAccessoryTest.main", revision: 1, theme: .dark, header: "Alice Cooper", message: "Night message")

        let passes = view.renderPasses
        var rendersInside = -1
        view.performPresentationUpdate {
            XCTAssertTrue(view.handle("update", [value(night)]))
            view.theme = .dark
            rendersInside = view.renderPasses - passes
        }
        for field in day { LoomHostText.shared.unregister(field.id) }

        XCTAssertEqual(rendersInside, 0, behaviors[4])
        XCTAssertGreaterThan(view.renderPasses, passes, behaviors[4])
        XCTAssertEqual(view.theme.identity, LoomTheme.dark.identity)
        try assertInstalled(view, night)
        XCTAssertEqual(view.textShapings, 0, behaviors[4])
        XCTAssertFalse(view.hasPendingUpdate)
    }

    func testDayNightDaySequenceInstallsEachStepInOrder() throws {
        var current = try register("chatAccessoryTest.main", revision: 0, theme: .light, header: "Alice Cooper", message: "First")
        let view = try mount(value(current))
        try assertInstalled(view, current)
        let steps: [(LoomTheme, String, String)] = [(.dark, "Bob Marley", "Second"), (.light, "Carol King", "Third"), (.dark, "Dave Brubeck", "Fourth")]
        var generations = current.map(\.generation)
        for (index, step) in steps.enumerated() {
            let next = try register("chatAccessoryTest.main", revision: index + 1, theme: step.0, header: step.1, message: step.2)
            let passes = view.renderPasses
            var rendersInside = -1
            view.performPresentationUpdate {
                view.handle("update", [value(next)])
                view.theme = step.0
                rendersInside = view.renderPasses - passes
            }
            for field in current { LoomHostText.shared.unregister(field.id) }
            XCTAssertEqual(rendersInside, 0, "\(behaviors[5]) step \(index)")
            XCTAssertEqual(view.theme.identity, step.0.identity, "\(behaviors[5]) step \(index)")
            try assertInstalled(view, next)
            XCTAssertNil(textElement(view, current[1].text), "\(behaviors[5]) step \(index) retires the previous message")
            for field in current { XCTAssertNil(LoomHostText.shared.entry(field.id)) }
            XCTAssertTrue(zip(next.map(\.generation), generations).allSatisfy { $0 > $1 }, "\(behaviors[5]) step \(index)")
            generations = next.map(\.generation)
            current = next
        }
        XCTAssertEqual(view.textShapings, 0, behaviors[5])
    }

    func testNestedPresentationUpdateJoinsTheOuterOne() throws {
        let day = try register("chatAccessoryTest.main", revision: 0, theme: .light, header: "Alice Cooper", message: "Outer")
        let view = try mount(value(day))
        let night = try register("chatAccessoryTest.main", revision: 1, theme: .dark, header: "Alice Cooper", message: "Inner")
        let passes = view.renderPasses
        var rendersAfterInner = -1
        view.performPresentationUpdate {
            view.performPresentationUpdate {
                view.handle("update", [value(night)])
            }
            rendersAfterInner = view.renderPasses - passes
            view.theme = .dark
        }
        XCTAssertEqual(rendersAfterInner, 0, behaviors[6])
        try assertInstalled(view, night)
    }

    func testScreenFirstThemeSwitchDrawsFallbackUntilTheNewRegistrationIsHandled() throws {
        let day = try register("chatAccessoryTest.main", revision: 0, theme: .light, header: "Alice Cooper", message: "Screen first")
        let view = try mount(value(day))
        try assertInstalled(view, day)

        view.theme = .dark
        for field in day {
            let fallback = try installedBox(view, field.text)
            XCTAssertNil(fallback.key.host, behaviors[7])
            XCTAssertEqual(fallback.string as String, field.text, behaviors[7])
        }

        let night = try register("chatAccessoryTest.main", revision: 1, theme: .dark, header: "Alice Cooper", message: "Screen first")
        XCTAssertTrue(view.handle("update", [value(night)]))
        view.updateNow()
        try assertInstalled(view, night)
    }

    func testSimultaneousScopesStayIsolatedAndReleaseWithoutAHold() throws {
        let baseline = LoomHostText.shared.count
        let first = try register("chatAccessoryTest.a", revision: 0, theme: .light, header: "Alice Cooper", message: "First accessory")
        let second = try register("chatAccessoryTest.b", revision: 0, theme: .light, header: "Bob Marley", message: "Second accessory")
        XCTAssertEqual(LoomHostText.shared.count, baseline + 4)
        let firstView = try mount(value(first))
        let secondView = try mount(value(second))
        try assertInstalled(firstView, first)
        try assertInstalled(secondView, second)
        let secondBoxes = try second.map { try installedBox(secondView, $0.text) }

        LoomHostText.shared.removeScope("chatAccessoryTest.a")
        for field in first { XCTAssertNil(LoomHostText.shared.entry(field.id), behaviors[8]) }
        for field in second { XCTAssertEqual(LoomHostText.shared.entry(field.id)?.generation, field.generation, behaviors[8]) }
        firstView.runtime.set("acc", value(first, registered: false))
        firstView.updateNow()
        for field in first { XCTAssertNil(try installedBox(firstView, field.text).key.host, behaviors[8]) }

        secondView.runtime.set("acc", value(second, width: 370))
        secondView.updateNow()
        let after = try second.map { try installedBox(secondView, $0.text) }
        for (a, b) in zip(secondBoxes, after) { XCTAssertTrue(a === b, behaviors[8]) }
        try assertInstalled(secondView, second)

        LoomHostText.shared.removeScope("chatAccessoryTest.b")
        for field in second { XCTAssertNil(LoomHostText.shared.entry(field.id), behaviors[8]) }
        XCTAssertEqual(LoomHostText.shared.count, baseline, behaviors[8])
    }
}
