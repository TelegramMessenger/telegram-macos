import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

private struct HiddenButtons {
    let document: Document
    private(set) var found: Set<String> = []

    init(_ document: Document) {
        self.document = document
        visit(document.root, inside: nil, path: "")
    }

    private func constant(_ node: Node, _ key: PropKey) -> Value? {
        guard case let .constant(value)? = node.prop(key) else { return nil }
        return value
    }

    private func effects(at action: Int32, _ seen: Set<Int32> = []) -> Set<String> {
        guard action >= 0, !seen.contains(action) else { return [] }
        return effects(of: document.actions[Int(action)].ops, seen.union([action]))
    }

    private func effects(of ops: [ActionOp], _ seen: Set<Int32>) -> Set<String> {
        ops.reduce(into: []) { found, op in
            switch op {
            case let .emit(name, _): found.insert(name)
            case let .set(slot, _), let .append(slot, _), let .remove(slot, _), let .toggle(slot), let .setField(slot, _, _, _), let .setIndex(slot, _, _): found.insert(document.state[Int(slot)].name)
            case let .host(function, _): found.insert(document.functions[Int(function)])
            case let .awaitHost(function, _, _, _, resume, _, _): found.formUnion(effects(at: resume, seen).union([document.functions[Int(function)]]))
            case let .animate(_, ops), let .timer(_, _, _, _, ops): found.formUnion(effects(of: ops, seen))
            case let .ifElse(_, then, otherwise): found.formUnion(effects(of: then + otherwise, seen))
            case let .jump(action): found.formUnion(effects(at: action, seen))
            default: break
            }
        }
    }

    private func effects(_ node: Node, _ keys: [PropKey]) -> Set<String> {
        keys.reduce(into: []) { found, key in
            if case let .action(index)? = node.prop(key) { found.formUnion(effects(at: index)) }
        }
    }

    private func closes(_ effect: String) -> Bool {
        ["close", "cancel", "hide", "dismiss"].contains { effect.localizedCaseInsensitiveContains($0) }
    }

    private mutating func visit(_ index: Int32, inside group: Set<String>?, path: String) {
        let node = document.nodes[Int(index)], role = constant(node, .accessibilityRole)?.asString ?? ""
        guard role != "none", constant(node, .hidden)?.isTruthy != true else { return }
        let path = constant(node, .id)?.asString.map { "\(path)/\($0)" } ?? path
        let taps = effects(node, [.onTap, .onAccessibilityPress]), isTapped = node.prop(.onTap) != nil || !taps.isEmpty
        var group = group
        if let offered = group {
            let missing = taps.union(effects(node, [.onChange])).subtracting(offered)
            if !missing.isEmpty { found.insert("\(path): \(missing.sorted().joined(separator: ", "))") }
        } else if !["groupWithChildren", "buttonWithChildren", "menu", "tabGroup"].contains(role), node.kind != .text {
            guard role != "image", taps.allSatisfy(closes) else { return }
            let named = ["button", "checkBox", "checkbox", "radioButton", "radio", "switch", "staticText", "staticTextValue", "text",
                         "sensitive", "link", "slider", "levelIndicator", "progressIndicator", "group", "row", "menuItem"].contains(role)
            if isTapped || named { group = effects(node, [.onAccessibilityAction, .onAccessibilityAdjust, .onChange, .onMenu]).union(taps) }
        }
        for child in node.children { visit(child, inside: group, path: path) }
    }
}

final class HiddenButtonTests: XCTestCase {
    func testAGroupLetsItsButtonsBeRead() throws {
        let packages = featureLoomFile("")
        let folders = try FileManager.default.contentsOfDirectory(at: packages, includingPropertiesForKeys: nil).filter { $0.lastPathComponent != "Loom" }.map { $0.appendingPathComponent("Sources") }
        let files = folders.flatMap { FileManager.default.enumerator(at: $0, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [] }
            .filter { $0.pathExtension == "loom" && !$0.path.contains("/Resources/") && ![".test.loom", ".mock.loom"].contains(where: $0.lastPathComponent.hasSuffix) }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram), libraries = LoomTelegramLibraries.registry()
        let lock = NSLock()
        var checked: [[String]] = []
        let done = DispatchGroup(), workers = ProcessInfo.processInfo.activeProcessorCount
        for worker in 0 ..< workers {
            done.enter()
            let thread = Thread {
                defer { done.leave() }
                for file in stride(from: worker, to: files.count, by: workers).map({ files[$0] }) {
                    let modules = LoomScreenBuild.moduleFiles(root: file.deletingLastPathComponent())
                    guard let source = try? String(contentsOf: file, encoding: .utf8),
                          let document = try? LoomCompiler.compile(source, prelude: prelude, libraries: libraries, modules: modules, sourceID: file.path) else { continue }
                    let hidden = HiddenButtons(document).found.map { "\(file.lastPathComponent) \($0)" }
                    lock.withLock { checked.append(hidden) }
                }
            }
            thread.stackSize = 1 << 25
            thread.start()
        }
        done.wait()
        XCTAssertGreaterThan(checked.count, 800)
        XCTAssertEqual(checked.flatMap { $0 }.sorted(), [])
    }
}
