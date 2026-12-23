import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTelegram
@testable import LoomUI

final class SearchFieldTests: XCTestCase {
    func make(_ source: String, width: CGFloat = 400, height: CGFloat = 200, prelude: Bool = false) throws -> (NSWindow, LoomView) {
        let doc = prelude ? try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app) : try LoomCompiler.compile(source)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 == "SearchField.Search" ? "Search" : $0 }), frame: NSRect(x: 0, y: 0, width: width, height: height), trust: .app)
        window.contentView = view
        view.updateNow()
        return (window, view)
    }

    func makeSettingsRoot(width: CGFloat = 400, height: CGFloat = 600, onSearch: @escaping (Bool, String, Bool) -> Void = { _, _, _ in }) throws -> (NSWindow, LoomView) {
        var directory = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { directory.deleteLastPathComponent() }
        let source = try String(contentsOf: directory.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.root.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("settingsRoot.state") { _, _, _ in return {} }
        libraries.implementAction("settingsRoot.search") { args, _ in
            onSearch(args[0].isTruthy, args[1].asString ?? "", args[2].isTruthy)
        }
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomScreenBuild.moduleFiles(root: directory.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom")))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        var context = LoomUIContext(theme: .light, localize: { $0 == "SearchField.Search" ? "Search" : $0 })
        context.libraries = libraries
        let view = LoomView(document: doc, context: context, frame: NSRect(x: 0, y: 0, width: width, height: height), trust: .app)
        window.contentView = view
        view.updateNow()
        return (window, view)
    }

    func search(_ view: LoomView, _ id: String = "q") -> LoomSearchField? {
        guard let e = view.element(id: id) else { return nil }
        return (view.nativeControl(for: e) as? LoomSearchFieldControl)?.search
    }

    func testSettingsSearchFieldPreservesGeometryAndReportsNavigation() throws {
        var focusEvents: [Bool] = []
        var queries: [String] = []
        var lastFocused = false
        let (window, view) = try makeSettingsRoot { focused, query, _ in
            if focused != lastFocused {
                lastFocused = focused
                focusEvents.append(focused)
            } else {
                queries.append(query)
            }
        }
        defer { window.close() }
        let field = try XCTUnwrap(search(view, "search"))
        XCTAssertEqual(field.frame, NSRect(x: 50, y: 50, width: 340, height: 30))
        XCTAssertEqual(field.style.placeholder, "Search")
        XCTAssertEqual(field.state, .none)

        field.change(state: .focus, animated: false)
        field.setString(" privacy ")
        view.updateNow()
        XCTAssertEqual(focusEvents, [true])
        XCTAssertEqual(queries, ["privacy"])

        field.cancelSearch()
        view.updateNow()
        XCTAssertEqual(field.state, .focus)
        XCTAssertEqual(queries, ["privacy", ""])

        field.cancelSearch()
        view.updateNow()
        XCTAssertEqual(field.state, .none)
        XCTAssertEqual(focusEvents, [true, false])

        field.change(state: .focus, animated: true)
        field.setString("appearance")
        window.makeFirstResponder(nil)
        view.updateNow()
        XCTAssertEqual(field.state, .focus)
        XCTAssertEqual(field.query, "appearance")

        field.cancel(false)
        view.updateNow()
        XCTAssertEqual(field.state, .none)
        XCTAssertEqual(focusEvents, [true, false, true, false])
    }

    func testSettingsSearchPaddingKeepsEmptySearchFocused() throws {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        try XCTSkipIf(session?["CGSSessionScreenIsLocked"] as? Bool == true, "synthetic clicks into a text view wait for a real mouse-up while the login session is locked")
        let (window, view) = try makeSettingsRoot()
        defer { window.close() }
        let wrapper = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        window.contentView = wrapper
        wrapper.addSubview(view)
        view.acceptsFocus = view.runtime.document.meta["acceptsFocus"]?.isTruthy ?? true
        XCTAssertFalse(view.acceptsFocus)
        let field = try XCTUnwrap(search(view, "search"))

        func click(at point: NSPoint) throws {
            let location = wrapper.convert(point, to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                let target = try XCTUnwrap(wrapper.hitTest(point))
                if type == .leftMouseDown {
                    target.mouseDown(with: event)
                } else {
                    target.mouseUp(with: event)
                }
            }
        }

        try click(at: NSPoint(x: 45, y: 535))
        XCTAssertEqual(field.state, .none)
        try click(at: NSPoint(x: 60, y: 535))
        XCTAssertTrue(window.firstResponder === field.textInput)
        try click(at: NSPoint(x: 45, y: 535))
        XCTAssertEqual(field.state, .focus)
        XCTAssertTrue(window.firstResponder === field.textInput)
    }

    func testCompilesToASearchFieldLayerWithThePlaceholder() throws {
        let (w, view) = try make("""
        state q = ""
        VStack(spacing: 0, alignment: .leading) { SearchField("Find", text: $q).id("q").frame(width: 300); Spacer() }
        """)
        let s = try XCTUnwrap(search(view))
        XCTAssertEqual(s.style.placeholder, "Find")
        XCTAssertEqual(s.frame.height, 30)
        XCTAssertEqual(s.frame.width, 300)
        XCTAssertEqual(s.style.background, LoomTheme.light.colors["surface"])
        XCTAssertTrue(s.host === view)
        XCTAssertTrue(s.layer.superlayer === view.element(id: "q")?.renderObject as? CALayer)
        w.close()
    }

    func testTypingWritesTheBindingAndRunsOnChange() throws {
        let (w, view) = try make("""
        state q = ""
        state seen = ""
        SearchField("Find", text: $q).id("q").onChange { seen = newValue }
        """)
        let s = try XCTUnwrap(search(view))
        s.change(state: .focus, animated: false)
        s.setString(" hello ")
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "q"), .string("hello"))
        XCTAssertEqual(view.runtime.value(of: "seen"), .string("hello"))
        s.cancel(false)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "q"), .string(""))
        w.close()
    }

    func testSlotChangesReachTheField() throws {
        let (w, view) = try make("""
        state q = ""
        SearchField("Find", text: $q).id("q")
        """)
        let s = try XCTUnwrap(search(view))
        s.change(state: .focus, animated: false)
        view.runtime.set("q", .string("abc"))
        view.updateNow()
        XCTAssertEqual(s.query, "abc")
        view.runtime.set("q", .string(""))
        view.updateNow()
        XCTAssertEqual(s.query, "")
        w.close()
    }

    func testEscapeClearsAndLeavesTheField() throws {
        let (w, view) = try make("""
        state q = ""
        SearchField("Find", text: $q).id("q")
        """)
        let s = try XCTUnwrap(search(view))
        s.change(state: .focus, animated: false)
        s.setString("abc")
        let input = try XCTUnwrap(s.input)
        XCTAssertTrue(s.textView(input, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        view.updateNow()
        XCTAssertEqual(s.query, "")
        XCTAssertEqual(view.runtime.value(of: "q"), .string(""))
        XCTAssertEqual(s.state, .none)
        w.close()
    }

    func testItIsTheFirstTextInputAndBecomingResponderFocusesIt() throws {
        let (w, view) = try make("""
        state q = ""
        state name = ""
        VStack { SearchField("Find", text: $q).id("q"); TextField("Name", text: $name) }
        """)
        XCTAssertTrue(view.hasTextInput)
        let s = try XCTUnwrap(search(view))
        let responder = try XCTUnwrap(view.firstTextInputResponder())
        XCTAssertTrue(responder === s.input)
        XCTAssertEqual(s.state, .none)
        XCTAssertTrue(w.makeFirstResponder(responder))
        XCTAssertEqual(s.state, .focus)
        XCTAssertTrue(w.firstResponder === s.input)
        XCTAssertEqual(s.holder.frame.minX, 10)
        w.makeFirstResponder(nil)
        XCTAssertEqual(s.state, .none)
        XCTAssertTrue(view.focusField(id: "q"))
        XCTAssertEqual(s.state, .focus)
        w.close()
    }

    func testSearchRowHasTheLegacyMetrics() throws {
        let (w, view) = try make("""
        state q = ""
        VStack(spacing: 0) { SearchRow(text: $q, id: "q"); Text("after").id("after"); Spacer() }
        """, width: 360, prelude: true)
        let s = try XCTUnwrap(search(view))
        XCTAssertEqual(s.frame, NSRect(x: 14, y: 10, width: 332, height: 30))
        XCTAssertEqual(view.element(id: "after")?.frame.minY, 50)
        XCTAssertEqual(s.style.placeholder, "Search")
        s.change(state: .focus, animated: false)
        s.setString("en")
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "q"), .string("en"))
        w.close()
    }

    func testRowEmitsSearchEvents() throws {
        let (w, view) = try make("""
        state q = ""
        state got = ""
        on search(id, text) { got = id + ":" + text }
        SearchRow(text: $q, id: "q", placeholder: "Languages")
        """, prelude: true)
        let s = try XCTUnwrap(search(view))
        XCTAssertEqual(s.style.placeholder, "Languages")
        s.change(state: .focus, animated: false)
        s.setString("x")
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "got"), .string("q:x"))
        w.close()
    }

    func testTheFieldSurvivesUpdatesAroundIt() throws {
        let (w, view) = try make("""
        state q = ""
        state first = true
        VStack(spacing: 0) { if first { Text("top") }; SearchField("Find", text: $q).id("q").key("search") }
        """)
        let s = try XCTUnwrap(search(view))
        s.change(state: .focus, animated: false)
        s.setString("keep")
        view.updateNow()
        view.runtime.set("first", .bool(false))
        view.updateNow()
        XCTAssertTrue(search(view) === s)
        XCTAssertEqual(s.query, "keep")
        w.close()
    }

    func testOnFocusReportsStateAndResponder() throws {
        let (w, view) = try make("""
        state q = ""
        state isFocused = false
        state isResponder = false
        state events = 0
        SearchField("Find", text: $q).id("q").onFocus {
            events = events + 1
            isFocused = focused
            isResponder = responder
        }
        """)
        let s = try XCTUnwrap(search(view))
        XCTAssertTrue(view.focusField(id: "q"))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "isFocused"), .bool(true))
        XCTAssertEqual(view.runtime.value(of: "isResponder"), .bool(true))
        s.setString("abc")
        w.makeFirstResponder(nil)
        view.updateNow()
        XCTAssertEqual(s.state, .focus)
        XCTAssertEqual(view.runtime.value(of: "isFocused"), .bool(true))
        XCTAssertEqual(view.runtime.value(of: "isResponder"), .bool(false))
        let before = view.runtime.value(of: "events")
        view.runtime.set("q", .string(""))
        view.updateNow()
        XCTAssertEqual(s.state, .none)
        XCTAssertEqual(view.runtime.value(of: "isFocused"), .bool(false))
        XCTAssertNotEqual(view.runtime.value(of: "events"), before)
        w.close()
    }

    func testTypingAndFocusUpdateTheScreenWithoutARunLoopTurn() throws {
        let (w, view) = try make("""
        state q = ""
        state seen = ""
        state focusedNow = false
        VStack(spacing: 0, alignment: .leading) {
            SearchField("Find", text: $q).id("q").frame(width: 300).onChange { seen = newValue }.onFocus { focusedNow = focused }
            Rect().frame(width: 10, height: 10).opacity(q == "" ? 1 : 0.5).id("echo")
            Rect().frame(width: 10, height: 10).opacity(focusedNow ? 0.25 : 1).id("state")
        }
        """)
        let s = try XCTUnwrap(search(view))
        s.change(state: .focus, animated: false)
        XCTAssertFalse(view.hasPendingUpdate)
        XCTAssertEqual(view.element(id: "state")?.style.opacity, 0.25)
        s.setString("news")
        XCTAssertFalse(view.hasPendingUpdate)
        XCTAssertEqual(view.runtime.value(of: "q"), .string("news"))
        XCTAssertEqual(view.runtime.value(of: "seen"), .string("news"))
        XCTAssertEqual(view.element(id: "echo")?.style.opacity, 0.5)
        s.cancel(false)
        XCTAssertFalse(view.hasPendingUpdate)
        XCTAssertEqual(view.element(id: "echo")?.style.opacity, 1)
        XCTAssertEqual(view.element(id: "state")?.style.opacity, 1)
        w.close()
    }

    func testClearingTheSlotKeepsAFocusedResponderInFocus() throws {
        let (w, view) = try make("""
        state q = ""
        SearchField("Find", text: $q).id("q")
        """)
        let s = try XCTUnwrap(search(view))
        XCTAssertTrue(view.focusField(id: "q"))
        s.setString("abc")
        view.updateNow()
        view.runtime.set("q", .string(""))
        view.updateNow()
        XCTAssertEqual(s.query, "")
        XCTAssertEqual(s.state, .focus)
        w.close()
    }

    func testLoadingAndBorderReachTheNativeField() throws {
        let (w, view) = try make("""
        state q = ""
        state busy = false
        SearchField("Find", text: $q).id("q").loading(busy).border(.accent, 1, opacity: 0.75)
        """)
        let s = try XCTUnwrap(search(view))
        XCTAssertFalse(s.isLoading)
        XCTAssertTrue(s.spinner.isHidden)
        XCTAssertEqual(s.layer.borderWidth, 1)
        XCTAssertEqual(s.layer.borderColor?.alpha ?? 0, 0.75, accuracy: 0.001)
        view.runtime.set("busy", .bool(true))
        view.updateNow()
        XCTAssertTrue(s.isLoading)
        s.change(state: .focus, animated: false)
        XCTAssertFalse(s.spinner.isHidden)
        view.runtime.set("busy", .bool(false))
        view.updateNow()
        XCTAssertTrue(s.spinner.isHidden)
        w.close()
    }

    func testThemeChangeRestylesTheField() throws {
        let (w, view) = try make("""
        state q = ""
        SearchField("Find", text: $q).id("q")
        """)
        let s = try XCTUnwrap(search(view))
        view.update(context: LoomUIContext(theme: .dark, localize: { $0 }))
        view.updateNow()
        let after = try XCTUnwrap(search(view))
        XCTAssertEqual(after.style.background, LoomTheme.dark.colors["surface"])
        _ = s
        w.close()
    }

    func testTintColoursTheMagnifierAndPlaceholderOnlyWhereItResolves() throws {
        let (w, view) = try make("""
        state q = ""
        VStack(spacing: 0) {
            SearchField("Find", text: $q).id("q")
            SearchField("Find", text: $q).id("t").tint("text|none")
        }
        """)
        let plain = try XCTUnwrap(search(view, "q"))
        let tinted = try XCTUnwrap(search(view, "t"))
        let text = try XCTUnwrap(LoomTheme.light.colors["text"])
        let secondary = try XCTUnwrap(LoomTheme.light.colors["secondary"])
        XCTAssertEqual(tinted.style.placeholderColor, text)
        XCTAssertEqual(plain.style.placeholderColor, secondary)
        XCTAssertNotEqual(tinted.style.searchImage.dataProvider?.data as Data?, plain.style.searchImage.dataProvider?.data as Data?)
        XCTAssertEqual(tinted.style.clearImage.dataProvider?.data as Data?, plain.style.clearImage.dataProvider?.data as Data?)
        view.update(context: LoomUIContext(theme: .dark, localize: { $0 }))
        view.updateNow()
        let dark = try XCTUnwrap(search(view, "t"))
        XCTAssertEqual(dark.style.placeholderColor, try XCTUnwrap(LoomTheme.dark.colors["secondary"]))
        w.close()
    }
}
