import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
@_spi(LoomDesktop) import LoomTools

final class DocumentEnvironment: LoomEnvironment {
    static let english: [String: String] = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return LoomPortableCheck.loadStrings(url.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"))
    }()

    let strings: [String: Value]

    init(strings: [String: Value]) {
        self.strings = strings
    }

    var loomLocale: Locale { Locale(identifier: "en_US_POSIX") }
    var loomTimeZone: TimeZone { TimeZone(identifier: "UTC") ?? .current }
    func localized(_ key: String) -> String { strings[key]?.asString ?? Self.english[key] ?? key }
    func formatted(_ key: String, _ args: [Value]) -> String? { nil }
    func host(_ index: Int32, _ args: [Value]) -> Value { .null }
    func imageSize(_ name: String) -> CGSize? { nil }
    func drawsSymbol(_ name: String) -> Bool? { nil }
}

final class DocumentScreen: LoomTestScreen, LoomRuntimeDelegate {
    let test: LoomTestState
    let runtime: LoomRuntime

    init(_ document: Document, registry: LoomLibraries, scenario: LoomScenario) throws {
        test = try LoomTestState(scenario, for: document, registry: registry)
        runtime = LoomRuntime(document: document, environment: DocumentEnvironment(strings: scenario.strings), initialState: scenario.state,
                              lazy: false, libraries: test.libraries(registry, for: document), trust: .app)
        runtime.delegate = self
        test.installClocks(on: runtime)
        runtime.activateSources()
        update()
    }

    var loomCallOrigin: AnyObject { self }
    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { test.record(name, args) }
    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}

    func update() { _ = runtime.flush() }
    func settle() {
        _ = RunLoop.current.run(mode: .default, before: .distantPast)
        update()
    }
    func pinShift(_ element: Element) -> CGFloat { 0 }

    func isVisible(_ element: Element) -> Bool {
        !sequence(first: element, next: { $0.parent }).contains { $0.style.hidden }
    }

    func hiddenReason(_ element: Element) -> String? { isVisible(element) ? nil : "it or a view around it is hidden" }
    func tapProblem(_ element: Element) -> String? { hiddenReason(element) }

    func tap(_ element: Element, at local: CGPoint?) -> Bool {
        guard isVisible(element) else { return false }
        if element.style.disabled { return true }
        guard let owner = tappable(element), let action = owner.style.onTap else { return false }
        runtime.perform(action: action, on: owner, directInput: true)
        return true
    }

    private func tappable(_ element: Element) -> Element? {
        if let above = sequence(first: element, next: { $0.parent }).first(where: { $0.style.onTap != nil }) { return above }
        var below: Element?
        func visit(_ node: Element) {
            guard below == nil, !node.style.hidden else { return }
            if node.style.onTap != nil { below = node; return }
            node.children.forEach(visit)
        }
        element.children.forEach(visit)
        return below
    }

    func enter(_ text: String, into element: Element) -> Bool {
        let value = Value.string(element.style.text + text)
        if element.style.binding != nil {
            runtime.writeBinding(element, value)
        } else if let action = element.style.onChange {
            runtime.perform(action: action, on: element, arguments: [value])
        } else {
            return false
        }
        return true
    }

    func openMenu(of element: Element, at local: CGPoint?) -> Bool { false }
    func focus(on element: Element) {}
    func press(_ key: String) -> Bool {
        if runtime.handle("key", [.string(key)]) { return true }
        if key == "return", let handler = runtime.document.meta["returnKey"]?.asString { return runtime.handle(handler) }
        return false
    }
    func scroll(_ element: Element, by distance: Double) {}
    func select(_ index: Int, in element: Element) -> Bool { false }
    func move(_ element: Element, to index: Int) -> String? { "rows cannot be moved without a window" }
}

public struct LoomDocumentOutcome {
    public let count: Int
    public let failures: [String]
}

public enum LoomDocumentTesting {
    static func document(_ name: String, in folder: URL) throws -> Document {
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let libraries = LoomTelegramLibraries.registry()
        let file = folder.appendingPathComponent(name + ".loom")
        return try LoomTestReport.compileFixture(file) { source in
            try LoomCompiler.compile(source, prelude: prelude, libraries: libraries, trust: .app, resources: LoomSVG.fileResolver(base: folder),
                                     modules: LoomScreenBuild.moduleFiles(root: folder), sourceID: file.path)
        }
    }

    public static func play(_ name: String, in folder: URL, skipping skipped: Set<String> = []) throws -> LoomDocumentOutcome {
        let registry = LoomTelegramLibraries.registry()
        let report = try LoomTestReport.run(folder.appendingPathComponent(name + ".test.loom"), filter: nil, scenario: nil) { screen in
            let document = try document(screen.deletingPathExtension().lastPathComponent, in: folder)
            return { scenario in try DocumentScreen(document, registry: registry, scenario: scenario) }
        }
        let failures = report.tests.compactMap { result in
            result.error.flatMap { skipped.contains(result.name) ? nil : "\(result.name) (line \(result.line)): \($0)" }
        }
        return LoomDocumentOutcome(count: report.tests.count, failures: failures)
    }
}
